#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `_ if CONDITION:` leaves what its condition refuses to the arms after it, for every kind of
# value. Without a condition `_` takes everything and must stay the last arm.
#
# Usage: test/parity/control_flow_and_patterns/match_forms/conditional_wildcards_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/conditional-wildcards.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "conditional wildcards smoke FAIL: $*" >&2; exit 1; }

# runs NAME: `main` of the program on standard input gives 0 at both levels.
runs() {
    local name="$1" level status
    cat > "$work/$name.elisa"
    for level in -O0 -O2; do
        "$ELISAC" "$level" -emit obj -o "$work/$name.o" "$work/$name.elisa" > "$work/out.txt" 2>&1 ||
            fail "$name does not build at $level: $(grep -v 'warning:' "$work/out.txt" | head -2 || true)"
        cc $ELISA_LINK_EXE_FLAGS "$work/$name.o" "$RUNTIME" -o "$work/$name" -lm -lpthread
        status=0
        "$work/$name" || status=$?
        [[ "$status" == 0 ]] || fail "$name ends with $status at $level"
    done
}

runs numbers <<'PROGRAM'
def said(number: i64) -> i64:
    match number:
        1: return 10
        _ if number > 5: return 7
        2 | 3: return 4
        _: return 0

def given(number: i64) -> i64:
    found: i64 = match number:
        1: 10
        _ if number > 5: 7
        _ if number > 3: 6
        _: 0
    found + (match number:
        _ if number == 1: 100
        _: 200
    )

# A statement need not have an arm for everything.
def counted(number: i64) -> i64:
    count: mutable i64 = 0
    match number:
        _ if number > 5: count <- 7
        _ if number > 3: count <- 6
    count

def main() -> i32:
    return 3 if counted(6) != 7 or counted(4) != 6 or counted(1) != 0
    return 1 if said(1) != 10 or said(6) != 7 or said(3) != 4 or said(4) != 0
    return 2 if given(1) != 110 or given(6) != 207 or given(4) != 206 or given(2) != 200
    0
PROGRAM

runs kinds <<'PROGRAM'
const enum Mode of u8:
    Slow
    Fast
    Odd

enum Shape:
    Dot(place: i64)
    Line(start: i64, end: i64)
    Nothing

def of_text(word: sview, deep: bool) -> i64:
    match word:
        "a": 10
        _ if deep: 7
        "b": 5
        _: 0

def of_mode(mode: Mode, deep: bool) -> i64:
    match mode:
        Mode.Slow: 10
        _ if deep: 7
        Mode.Fast: 5
        Mode.Odd: 1

def of_shape(shape: Shape, deep: bool) -> i64:
    match shape:
        Shape.Dot(place): place
        _ if deep: 7
        Shape.Line(start, end): start + end
        Shape.Nothing: 0

def of_bool(sure: bool, deep: bool) -> i64:
    match sure:
        true if deep: 10
        _ if deep: 7
        _: 0

def main() -> i32:
    return 1 if of_text("a", true) != 10 or of_text("b", true) != 7 or of_text("b", false) != 5 or of_text("c", false) != 0
    return 2 if of_mode(Mode.Slow, true) != 10 or of_mode(Mode.Odd, true) != 7 or of_mode(Mode.Fast, false) != 5 or of_mode(Mode.Odd, false) != 1
    return 3 if of_shape(Shape.Dot(3), true) != 3 or of_shape(Shape.Nothing, true) != 7
    return 4 if of_shape(Shape.Line(4, 5), false) != 9 or of_shape(Shape.Nothing, false) != 0
    return 5 if of_bool(true, true) != 10 or of_bool(false, true) != 7 or of_bool(true, false) != 0
    0
PROGRAM

cat > "$work/early.elisa" <<'PROGRAM'
def said(number: i64) -> i64:
    match number:
        1: 10
        _: 7
        2: 4
PROGRAM
"$ELISAC" -emit check "$work/early.elisa" > "$work/out.txt" 2>&1 && fail "an early _ without a condition is accepted"
grep -qF "wildcard match arm must be the final arm" "$work/out.txt" || fail "an early _ is refused with: $(head -1 "$work/out.txt")"
echo "conditional wildcards smoke OK: what the condition of _ refuses goes to the arms after it"
