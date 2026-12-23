#!/usr/bin/env bash
# Conditional raises and the arms of a `catch`.
#
# `raise (A if c else B)` raises one of two errors. `raise A if c else B` as a statement reads
# `(raise A) if c else B`, so `B` was dropped without a word; it is refused, while an `else`
# that does something or gives a value keeps its meaning. A `catch` arm may name an error case
# and may name a success that has no value. `error Low.Shape:` is refused: it bound the error to
# `Low` and took every error.
#
# Usage: test/parity/error_handling/catch_arms/conditional_raise_and_case_arms_smoke.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-raise-arms.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "conditional raise and case arms smoke FAILED: $*" >&2; exit 1; }

# program NAME: standard input between the shared declarations and a `main` that returns the
# outcomes of `high(0)` to `high(3)` as the digits of a number in base 4.
program() {
  {
    printf '%s\n' 'error Low:' '    Shape' '    Gone' '    Late' 'error High:' '    Shape' '    Gone' '    Late' \
      'def low(value: i32) -> void error[Low]:' '    raise Low.Shape if value == 1' '    raise Low.Gone if value == 2' \
      '    raise Low.Late if value == 3' 'def work() -> void:' '    pass'
    cat
    printf '%s\n' 'def code(value: i32) -> i32:' '    catch high(value):' '        _: 0' '        High.Shape: 1' \
      '        High.Gone: 2' '        High.Late: 3' 'def main() -> i32:' \
      '    code(0) * 64 + code(1) * 16 + code(2) * 4 + code(3)'
  } >"$WORK/$1.elisa"
}

answers() {
  program "$1"
  "$STAGE1" -emit exe -o "$WORK/$1" "$WORK/$1.elisa" 2>"$WORK/$1.log" || { cat "$WORK/$1.log" >&2; fail "$1 was refused"; }
  local answer=0
  "$WORK/$1" || answer=$?
  [[ "$answer" == "$2" ]] || fail "$1 answered $answer, not $2"
}

refused() {
  program "$1"
  ! "$STAGE1" -emit exe -o "$WORK/$1" "$WORK/$1.elisa" >"$WORK/$1.log" 2>&1 || fail "$1 was accepted"
  grep -Fq -- "$2" "$WORK/$1.log" || { cat "$WORK/$1.log" >&2; fail "$1 was refused for another reason"; }
}

answers cases 27 <<'ELISA'
def high(value: i32) -> void error[High]:
    catch low(value):
        done:
            pass
        Low.Shape: raise High.Shape
        Low.Gone: raise High.Gone
        Low.Late: raise High.Late
ELISA
answers named_void_success 26 <<'ELISA'
def high(value: i32) -> void error[High]:
    catch low(value):
        done: done
        error reason: raise (High.Shape if reason == Low.Shape else High.Gone)
ELISA
answers other_raise 26 <<'ELISA'
def high(value: i32) -> void error[High]:
    return if value == 0
    raise High.Shape if value == 1 else raise High.Gone
ELISA
answers acting_else 16 <<'ELISA'
def high(value: i32) -> void error[High]:
    raise High.Shape if value == 1 else work()
ELISA
answers value_else 16 <<'ELISA'
def high(value: i32) -> i32 error[High]:
    raise High.Shape if value == 1 else 5
ELISA

refused dropped_else '`else High.Gone` is a value here and is never raised' <<'ELISA'
def high(value: i32) -> void error[High]:
    raise High.Shape if value == 1 else High.Gone
ELISA
# Where a number is returned, the tag of the error was returned as the result.
refused returned_else '`else High.Gone` is a value here and is never raised' <<'ELISA'
def high(value: i32) -> i32 error[High]:
    raise High.Shape if value == 1 else High.Gone
ELISA
refused returned_else_of_an_arm '`else High.Gone` is a value here and is never raised' <<'ELISA'
def high(value: i32) -> i32 error[High]:
    catch low(value):
        _: 5
        error reason: raise High.Shape if reason == Low.Shape else High.Gone
ELISA
refused prefixed_case 'expected :, got .' <<'ELISA'
def high(value: i32) -> void error[High]:
    catch low(value):
        done:
            pass
        error Low.Shape:
            raise High.Shape
        error _:
            raise High.Gone
ELISA
echo "conditional raise and case arms smoke OK"
