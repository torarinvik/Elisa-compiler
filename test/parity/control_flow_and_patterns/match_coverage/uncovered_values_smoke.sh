#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A `match` statement over a number, a character or a text may leave values out. The program
# goes on after the match with such a value, as with Stage0. It ran into a place that the compiler
# took for unreachable: a trap at -O0 and the answer of another arm at -O2.
#
# Usage: test/parity/control_flow_and_patterns/match_coverage/uncovered_values_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/uncovered-values.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "uncovered values smoke FAIL: $*" >&2; exit 1; }

# gives NAME STATUS: the program on standard input ends with STATUS at both levels.
gives() {
    local name="$1" expected="$2" level status
    cat > "$work/$name.elisa"
    for level in -O0 -O2; do
        "$ELISAC" "$level" -emit obj -o "$work/$name.o" "$work/$name.elisa" > "$work/out.txt" 2>&1 ||
            fail "$name does not build at $level: $(grep -v 'warning:' "$work/out.txt" | head -2 || true)"
        cc $ELISA_LINK_EXE_FLAGS "$work/$name.o" "$RUNTIME" -o "$work/$name" -lm -lpthread
        status=0
        "$work/$name" || status=$?
        [[ "$status" == "$expected" ]] || fail "$name gives $status at $level, not $expected"
    done
}

gives number 7 <<'PROGRAM'
def chosen(number: i64) -> i64:
    found: mutable i64 = 7
    match number:
        1: found <- 10
        2: found <- 20
    return found

def main(count: i32) -> i32:
    return chosen(count.i64() + 4).i32()
PROGRAM

gives text 7 <<'PROGRAM'
def chosen(word: sview) -> i64:
    found: mutable i64 = 7
    match word:
        "one": found <- 10
        "two": found <- 20
    return found

def main(count: i32) -> i32:
    return chosen("three" if count == 1 else "one").i32()
PROGRAM

# Every arm leaves, has a guard or is a range, and the value is a character, a byte or a C string.
gives forms 0 <<'PROGRAM'
const LIMIT: i64 = 40

def leaves(number: i64) -> i64:
    match number:
        1: return 10
        2 | 3: return 20
        LIMIT: return 40
    7

def guarded(number: i64) -> i64:
    match number:
        1 if number > 5: return 10
        2 | 9 if number > 8: return number
    7

def ranged(number: u8) -> i64:
    match number:
        0..<10: return 1
        20..<30: return 2
    7

def letter(character: char) -> i64:
    match character:
        'a': return 1
        'b': return 2
    7

def pointed(text: cstr) -> i64:
    match text:
        "one": return 1
        "two": return 2
    7

def repeated(count: i64) -> i64:
    for number in 0..<count |total: i64 = 0| -> total:
        match number:
            1: total <- total + 10
            3: total <- total + 30

def main() -> i32:
    return 1 if leaves(1) != 10 or leaves(3) != 20 or leaves(40) != 40 or leaves(9) != 7
    return 2 if guarded(1) != 7 or guarded(9) != 9 or guarded(4) != 7
    return 3 if ranged(9) != 1 or ranged(25) != 2 or ranged(200) != 7
    return 4 if letter('b') != 2 or letter('z') != 7
    return 5 if pointed("two") != 2 or pointed("three") != 7
    return 6 if repeated(6) != 40
    0
PROGRAM

# Arms that name every variant of an enum leave nothing out: nothing need follow the match.
gives variants 0 <<'PROGRAM'
const enum Step of i64:
    Up = 1
    Down = 2

def height(step: Step) -> i64:
    match step:
        Step.Up: return 5
        Step.Down: return 6

def main() -> i32:
    0 if height(Step.Up) == 5 and height(Step.Down) == 6 else 1
PROGRAM
echo "uncovered values smoke OK: the program goes on after a match that takes no arm"
