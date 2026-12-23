#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `match reason:` over a caught error of several families, `error[First, Second]`: each arm names a
# variant with its own family, with its fields or without. The backend declined such a match. An error
# of several families numbers all variants anew, so the first of each family must not be confused.
# A variant of a family that the error does not have is refused.
#
# Usage: test/parity/error_handling/catch_arms/match_error_families_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/match-error-families.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "match error families smoke FAIL: $*" >&2; exit 1; }

cat > "$work/program.elisa" <<'EOF'
error Second:
    High(over: i64)
    Highest

error First:
    Low(by: i64, twice: i64)
    Lowest

error Plain:
    One
    Two

error Other:
    Three
    Four

def tried(number: i64) -> i64 error[Second, First]:
    raise First.Lowest if number < -50
    raise First.Low(0 - number, 0 - number * 2) if number < 0
    raise Second.Highest if number > 50
    raise Second.High(number - 5) if number > 5
    number

def read(number: i64) -> i64:
    catch tried(number):
        good: good
        error reason:
            match reason:
                First.Low(by, twice): 100 + by * 10 + twice
                First.Lowest: 150
                Second.High(over): 200 + over
                Second.Highest: 300

def valued(number: i64) -> i64:
    result: i64 = catch tried(number):
        good: good
        error reason:
            match reason:
                First.Low(by, _): 101 + by
                First.Lowest: 151
                Second.High(over): 201 + over
                Second.Highest: 301
    result

def plain(number: i64) -> i64 error[Plain, Other]:
    raise Plain.One if number == 1
    raise Plain.Two if number == 2
    raise Other.Three if number == 3
    raise Other.Four if number == 4
    number

def named(number: i64) -> i64:
    catch plain(number):
        good: good
        error reason:
            match reason:
                Other.Three | Plain.Two: 23
                Plain.One: 10
                _: 40

def stored(number: i64) -> i64:
    catch plain(number):
        good: good
        error reason:
            answer: i64 = match reason:
                Other.Four | Plain.One: 41
                Other.Three: 30
                Plain.Two: 20
            answer

def main() -> i32:
    return 1 if read(2) != 2 or valued(2) != 2
    return 2 if read(-1) != 112 or valued(-1) != 102
    return 3 if read(-90) != 150 or valued(-90) != 151
    return 4 if read(9) != 204 or valued(9) != 205
    return 5 if read(90) != 300 or valued(90) != 301
    return 6 if named(1) != 10 or named(2) != 23 or named(3) != 23 or named(4) != 40 or named(5) != 5
    return 7 if stored(1) != 41 or stored(2) != 20 or stored(3) != 30 or stored(4) != 41
    0
EOF
for level in -O0 -O2; do
    "$ELISAC" -emit obj "$level" -o "$work/program.o" "$work/program.elisa" > "$work/out.txt" 2>&1 ||
        fail "$level refused: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    cc $ELISA_LINK_EXE_FLAGS "$work/program.o" "$RUNTIME" -o "$work/program"
    status=0; "$work/program" || status=$?
    [[ "$status" == 0 ]] || fail "$level: check $status failed"
done

sed 's/Plain.One: 10/Second.Highest: 10/' "$work/program.elisa" > "$work/refused.elisa"
cmp -s "$work/program.elisa" "$work/refused.elisa" && fail "the program to refuse is unchanged"
if "$ELISAC" -emit obj -o "$work/refused.o" "$work/refused.elisa" > "$work/out.txt" 2>&1; then fail "accepted a variant of a foreign family"; fi
[[ ! -e "$work/refused.o" ]] || fail "wrote an object for a variant of a foreign family"
echo "match error families smoke OK: errors of several families are matched at O0/O2"
