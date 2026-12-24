#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A pattern never gives what it matches the name of a constant or of a type. Where the name of a
# constant cannot be a comparison, and for every bare name of a type, the compiler says so. An arm
# `Round:` for an enum `Round` took every value before.
#
# Usage: test/parity/control_flow_and_patterns/known_names/names_refused_in_patterns_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/names-refused.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "names refused in patterns smoke FAIL: $*" >&2; exit 1; }

cat > "$work/known.elisa" <<'PROGRAM'
const LIMIT: i64 = 9
const CORNER: Point = Point{across: 1, down: 2}

struct Point:
    across: i64
    down: i64

enum Shape: pass

enum Round is Shape:
    Circle(radius: i64)
    Oval

enum Square is Shape:
    Plain(side: i64)

PROGRAM

# refused WORDS: the program on standard input, after the declarations above, is refused with WORDS once.
refused() {
    local words="$1" count
    cat "$work/known.elisa" - > "$work/program.elisa"
    if "$ELISAC" -emit check "$work/program.elisa" > "$work/out.txt" 2>&1; then
        fail "accepted, though \"$words\" was expected: $(tail -n 4 "$work/program.elisa")"
    fi
    count="$(grep -cF "$words" "$work/out.txt" || true)"
    [[ "$count" -ge 1 ]] || fail "\"$words\" is missing: $(grep -v 'warning:' "$work/out.txt" | head -3 || true)"
}

accepted() {
    cat "$work/known.elisa" - > "$work/program.elisa"
    "$ELISAC" -emit check "$work/program.elisa" > "$work/out.txt" 2>&1 ||
        fail "refused: $(grep -v 'warning:' "$work/out.txt" | head -3 || true)"
}

refused '"Round" is a type' <<'PROGRAM'
def kind(shape: Shape) -> i64:
    match shape:
        Round: 1
        Square.Plain(side): side
PROGRAM
refused '"Point" is a type' <<'PROGRAM'
def kind(first: i64, second: i64) -> i64:
    match first, second:
        1, Point: 1
        _, _: 0
PROGRAM
refused '"Shape" is a type' <<'PROGRAM'
def radius(shape: Round) -> i64:
    match shape:
        Round.Circle(Shape): 1
        Round.Oval: 0
PROGRAM
refused '"LIMIT" is a constant, so a pattern' <<'PROGRAM'
def total(point: Point) -> i64:
    let Point{across: LIMIT, down} = point
    LIMIT + down
PROGRAM
refused '"LIMIT" is a constant, so a pattern' <<'PROGRAM'
def kind(shape: Shape) -> i64:
    match shape:
        Round LIMIT: 1
        Square.Plain(side): side
PROGRAM
refused '"LIMIT" is a constant, so `is`' <<'PROGRAM'
def kind(value: i64?) -> i64:
    if value is LIMIT:
        return LIMIT
    0
PROGRAM
refused '"LIMIT" is a constant, so `is`' <<'PROGRAM'
def kind(shape: Round) -> i64:
    if shape is Round.Circle(LIMIT):
        return LIMIT
    0
PROGRAM
refused 'cannot compare with the constant "CORNER"' <<'PROGRAM'
def kind(first: i64, second: i64) -> i64:
    match first, second:
        1, CORNER: 1
        _, _: 0
PROGRAM
refused '"LIMIT" is a constant that a local or a parameter' <<'PROGRAM'
def kind(first: i64, LIMIT: i64) -> i64:
    match first, 1:
        LIMIT, 1: 1
        _, _: 0
PROGRAM

# Names that nothing else has, a whole family with a name or `_`, and a test for a family.
accepted <<'PROGRAM'
def kind(shape: Shape) -> i64:
    match shape:
        Round round: 1
        Square.Plain(side): side

def any_round(shape: Shape) -> bool:
    shape is Round

def total(point: Point, limit: i64) -> i64:
    match point:
        Point{across, down: limit}: across + limit
PROGRAM
echo "names refused in patterns smoke OK: no pattern takes the name of a constant or of a type"
