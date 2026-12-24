#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `match reason:` over a caught error of several families, `error[First, Second]`: each arm names a
# variant with its own family, with its fields or without. `reason is First.Low(by, twice)` tests a
# single variant in the same way. The backend declined both. An error
# of several families numbers all variants anew, so the first of each family must not be confused.
# `Plain first:` takes a whole family, in a `catch` as well (whole_error_families.elisa). A variant or a
# family that the error does not have is refused, and so is a match that leaves an error out.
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

def shared(number: i64) -> i64:
    catch tried(number):
        good: good
        error reason:
            match reason:
                Second.Highest | First.Low(_, _): 1000
                _: 2000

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

error Round:
    Case(number: i32)

error Square:
    Shape

def run(value: i32) -> void error[Round, Square]:
    raise Round.Case(value) if value > 1
    raise Square.Shape if value > 0

def without_a_value(value: i32) -> i32:
    catch run(value):
        _: 0
        error reason:
            match reason:
                Round.Case(number): number - 3
                Square.Shape: 90

def told(number: i64) -> i64:
    catch tried(number):
        good: good
        error reason:
            return 100 if reason is First.Lowest
            if reason is First.Low(by, twice):
                return 200 + by + twice
            return 300 if reason is Second.Highest
            400 if reason is Second.High(_) else 0

def told_plain(number: i64) -> i64:
    catch plain(number):
        good: good
        error reason:
            return 10 if reason is Plain.One
            return 23 if reason is (Other.Three | Plain.Two)
            40 if reason is Other.Four else 0

def main() -> i32:
    return 1 if read(2) != 2 or valued(2) != 2
    return 2 if read(-1) != 112 or valued(-1) != 102
    return 3 if read(-90) != 150 or valued(-90) != 151
    return 4 if read(9) != 204 or valued(9) != 205
    return 5 if read(90) != 300 or valued(90) != 301
    return 6 if named(1) != 10 or named(2) != 23 or named(3) != 23 or named(4) != 40 or named(5) != 5
    return 7 if stored(1) != 41 or stored(2) != 20 or stored(3) != 30 or stored(4) != 41
    return 8 if shared(-1) != 1000 or shared(90) != 1000 or shared(9) != 2000 or shared(-90) != 2000
    return 9 if without_a_value(3) != 0 or without_a_value(7) != 4 or without_a_value(1) != 90 or without_a_value(0) != 0
    return 10 if told(-90) != 100 or told(-1) != 203 or told(90) != 300 or told(9) != 400 or told(3) != 3
    return 11 if told_plain(1) != 10 or told_plain(2) != 23 or told_plain(3) != 23 or told_plain(4) != 40 or told_plain(7) != 7
    0
EOF
families="$REPO_ROOT/test/repro/error_handling/catch_qualified_families/whole_error_families.elisa"
for source in "$work/program.elisa" "$families"; do
    for level in -O0 -O2; do
        "$ELISAC" -emit obj "$level" -o "$work/program.o" "$source" > "$work/out.txt" 2>&1 ||
            fail "$source $level refused: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
        cc $ELISA_LINK_EXE_FLAGS "$work/program.o" "$RUNTIME" -o "$work/program"
        status=0; "$work/program" || status=$?
        [[ "$status" == 0 ]] || fail "$source $level: check $status failed"
    done
done

sed 's/Plain.One: 10/Second.Highest: 10/' "$work/program.elisa" > "$work/refused.elisa"
cmp -s "$work/program.elisa" "$work/refused.elisa" && fail "the program to refuse is unchanged"
if "$ELISAC" -emit obj -o "$work/refused.o" "$work/refused.elisa" > "$work/out.txt" 2>&1; then fail "accepted a variant of a foreign family"; fi
[[ ! -e "$work/refused.o" ]] || fail "wrote an object for a variant of a foreign family"

# Each of these bodies, for an error of the families Plain and Other, is refused with its message.
refused() {
    sed -n '/^error Plain:/,/^def tried/p' "$work/program.elisa" | sed '$d' > "$work/$1.elisa"
    sed -n '/^def plain(/,/^    number$/p' "$work/program.elisa" >> "$work/$1.elisa"
    printf '\nerror Round:\n    Case\n\ndef told(number: i64) -> i64:\n    catch plain(number):\n        good: good\n%s\n' "$3" >> "$work/$1.elisa"
    if "$ELISAC" -emit obj -o "$work/$1.o" "$work/$1.elisa" > "$work/out.txt" 2>&1; then fail "accepted $1"; fi
    grep -qF "$2" "$work/out.txt" || fail "$1: another message: $(grep -v 'warning:' "$work/out.txt" | head -2 || true)"
}
refused family_left_out 'missing variants: Other.Three' '        error reason:
            match reason:
                Plain.One: 1
                Plain.Two: 2'
refused variant_left_out 'missing variants: Plain.Two' '        error reason:
            match reason:
                Plain.One: 1
                Other second: 2'
refused family_left_out_of_a_catch 'non-exhaustive catch over Other; missing Other.Four, Other.Three' '        Plain first: 1'
refused foreign_family 'catch arm "Round" does not match' '        error reason:
            match reason:
                Round first: 1
                _: 2'
refused family_as_a_test '"Plain" is a whole error family, which `is` does not test' '        error reason: 1 if reason is Plain else 2'
refused foreign_test 'the caught error is never Round.Case' '        error reason: 1 if reason is Round.Case else 2'

# The formatter prints the arms as they were written.
"$ELISAC" -emit fmt -o "$work/families.fmt" "$families" > "$work/out.txt" 2>&1 || fail "the formatter refused: $(head -1 "$work/out.txt")"
grep -q '^        Plain first:$' "$work/families.fmt" && grep -q '^        error rest:$' "$work/families.fmt" || fail "the formatter lost an arm for a family"
if grep -q '__caught_error' "$work/families.fmt"; then fail "the formatter shows a name of the compiler"; fi
echo "match error families smoke OK: errors of several families are matched and tested at O0/O2"
