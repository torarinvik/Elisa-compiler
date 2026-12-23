#!/usr/bin/env bash
# A value without a reference, a view or storage of its own depends on no region. A function that
# owns a region may return such a value, also where a call that was given the region's owner made
# it, and may use it after the region has ended. What does refer to the region is still refused.
#
# Usage: test/parity/regions_and_memory/owned_regions/plain_result_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/plain-result.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "plain result smoke FAIL: $1" >&2; exit 1; }

cat > "$work/prelude" <<'PROGRAM'
struct Report:
    answered: i64

struct Nested:
    report: Report
    pair: (left: i64, right: f64)
    small: i64[4]
    maybe: i64?

struct Rows:
    rows: view[i64]

struct Kept:
    memory: owned region
    numbers: mutable darray[i64] @memory

def kept_of() -> Kept can[Memory.Allocate]:
    region memory
    Kept{memory: move memory, numbers: [7, 8, 9]}

def report(kept: Kept&) -> Report:
    Report{answered: kept.numbers.count.i64()}

def nested(kept: Kept&) -> Nested:
    Nested{report: report(kept), pair: (left: 1, right: 2.0), small: [1, 2, 3, 4], maybe: 5}

def rows(kept: Kept&) -> Rows:
    Rows{rows: kept.numbers[:]}

PROGRAM

# program NAME TYPE VALUE TEST ENDING: a function that owns a region gives VALUE, of TYPE, in the
# way that ENDING says, and its caller tests it.
program() {
  local name="$1" type="$2" value="$3" test="$4" ending="$5"
  { cat "$work/prelude"
    printf 'def made() -> %s can[Memory.Allocate, Abort.Panic]:\n    kept: mutable Kept = kept_of()\n' "$type"
    case "$ending" in
      returned) printf '    %s\n' "$value" ;;
      bound) printf '    result: %s = %s\n    result\n' "$type" "$value" ;;
      destroyed) printf '    result: %s = %s\n    destroy kept\n    result\n' "$type" "$value" ;;
    esac
    printf '\ndef main() -> i64:\n    can Memory.Allocate, Abort.Panic:\n        got: %s = made()\n        0 if got%s else 1\n' "$type" "$test"
  } > "$work/$name.elisa"
}

runs() {
  local ending level status
  for ending in returned bound destroyed; do
    program "$1" "$2" "$3" "$4" "$ending"
    for level in -O0 -O2; do
      "$ELISAC" "$level" -emit exe -o "$work/$1" "$work/$1.elisa" > "$work/log" 2>&1 ||
        { grep -v warning "$work/log" >&2; fail "$1, $ending, does not build at $level"; }
      status=0; "$work/$1" || status=$?
      [ "$status" -eq 0 ] || fail "$1, $ending, exits with $status at $level"
    done
  done
}

refused() {
  local ending
  for ending in returned bound destroyed; do
    program "$1" "$2" "$3" "$4" "$ending"
    ! "$ELISAC" -emit exe -o "$work/$1" "$work/$1.elisa" > "$work/log" 2>&1 || fail "$1, $ending, was accepted"
    grep -q 'region dependency facts' "$work/log" || { cat "$work/log" >&2; fail "$1, $ending, is refused for another reason"; }
  done
}

runs called Report 'report(&kept)' '.answered == 3'
runs written Report 'Report{answered: kept.numbers[0]}' '.answered == 7'
runs nested Nested 'nested(&kept)' '.small[2] == 3'
runs tuple '(left: i64, right: i64)' '(left: kept.numbers[0], right: kept.numbers[1])' '.right == 8'
runs array 'i64[2]' '[kept.numbers[0], kept.numbers[1]]' '[1] == 8'
refused rows Rows 'rows(&kept)' '.rows[0] == 7'
refused written_rows Rows 'Rows{rows: kept.numbers[:]}' '.rows[0] == 7'
refused storage 'darray[i64]' 'kept.numbers' '[0] == 7'

# The report of a function whose effect is handled by one that borrows the region's owner.
{ cat "$work/prelude"
  cat <<'PROGRAM'
error RunError:
    Refused

effect Host:
    def ask(number: i64) -> i64

def runner(number: i64) -> Report error[RunError] can[Host]:
    raise RunError.Refused if number < 0
    Report{answered: Host.ask(number)}

handler static Asked(kept: Kept&) for Host:
    def ask(number: i64) -> i64:
        kept.numbers.count.i64() + number

def ran(kept: Kept&, number: i64) -> Report error[RunError]:
    can Host with Asked(kept):
        return try runner(number)

def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        kept: Kept = kept_of()
        catch ran(&kept, 4):
            report: 0 if report.answered == 7 else 1
            error _: 2
PROGRAM
} > "$work/handled.elisa"
for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/handled" "$work/handled.elisa" > "$work/log" 2>&1 ||
    { grep -v warning "$work/log" >&2; fail "a handled report does not build at $level"; }
  "$work/handled" || fail "a handled report is wrong at $level"
done
echo "plain result smoke PASS"
