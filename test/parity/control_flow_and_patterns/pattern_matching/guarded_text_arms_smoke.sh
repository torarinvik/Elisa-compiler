#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The arms of a `match` statement over a text may have guards. The backend declined the function.
# An arm whose guard does not hold leaves the text to the arms after it, and what the arm names is
# not there for them. A text that no arm takes leaves the program to go on after the match, where it
# ran into nothing before.
#
# Usage: test/parity/control_flow_and_patterns/pattern_matching/guarded_text_arms_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/guarded-text.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "guarded text arms smoke FAIL: $*" >&2; exit 1; }

cat > "$work/run.elisa" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"

def by_view(text: sview, other: sview, told: mutable darray[i64]&) -> void can[Abort.Panic, Memory.Allocate]:
    given: i64 = 9
    match text:
        "" if other == "":
            told.push(1)
        "":
            told.push(2)
        "a" | "b" if other == "c":
            told.push(3)
        given if given.len == 3:
            told.push(given.len.i64() + 1)
        "a":
            told.push(given)
        _ if other == "c":
            told.push(6)
        _:
            told.push(7)
def by_pointer(text: cstr, number: i64) -> i64:
    match text:
        "a" if number > 5:
            return 1
        "a":
            return 2
        _ if number > 5:
            return 3
        _:
            return 4
def by_no_arm(text: sview, number: i64) -> i64:
    match text:
        "a":
            return 1
        "b" if number > 5:
            return 2
    3
def by_no_arm_of_a_pointer(text: cstr, number: i64) -> i64:
    match text:
        "a":
            return 1
        _ if number > 5:
            return 2
    3
def main() -> i32 can[Abort.Panic, Memory.Allocate]:
    told: mutable darray[i64] = []
    by_view("", "", &told)
    by_view("", "x", &told)
    by_view("b", "c", &told)
    by_view("abc", "x", &told)
    by_view("a", "x", &told)
    by_view("b", "x", &told)
    by_view("d", "c", &told)
    expected: darray[i64] = [1, 2, 3, 4, 9, 7, 6]
    for number, place in expected.enumerate():
        return place.i32() + 1 if told[place] != number
    return 11 if by_pointer("a", 6) != 1 or by_pointer("a", 5) != 2
    return 12 if by_pointer("b", 6) != 3 or by_pointer("b", 5) != 4
    return 13 if by_no_arm("a", 1) != 1 or by_no_arm("b", 6) != 2 or by_no_arm("b", 5) != 3 or by_no_arm("c", 6) != 3
    return 14 if by_no_arm_of_a_pointer("a", 1) != 1 or by_no_arm_of_a_pointer("b", 6) != 2 or by_no_arm_of_a_pointer("b", 5) != 3
    0
EOF
for level in -O0 -O2; do
    "$ELISAC" "$level" -emit obj -o "$work/run.o" "$work/run.elisa" > "$work/log" 2>&1 || fail "$level: $(grep -v 'warning:' "$work/log" | head -3)"
    cc $ELISA_LINK_EXE_FLAGS "$work/run.o" "$RUNTIME" -o "$work/run"
    "$work/run" || fail "$level: exit $?; the number names the check in main"
done
echo "guarded text arms smoke OK"
