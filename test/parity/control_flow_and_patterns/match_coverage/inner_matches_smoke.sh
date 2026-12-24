#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A `match` that gives a value must have one for everything, also where it stands within an
# expression. As an argument, an operand or the value of another arm it was not checked, and gave
# an undefined value for what it left out.
#
# Usage: test/parity/control_flow_and_patterns/match_coverage/inner_matches_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/inner-matches.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "inner matches smoke FAIL: $*" >&2; exit 1; }

cat > "$work/known.elisa" <<'PROGRAM'
enum Color:
    Red
    Green
    Blue

struct Paint:
    color: Color
    layers: i64

def twice(value: i64) -> i64: value * 2

PROGRAM

# checks NAME WORDS: the program on standard input is refused once with WORDS, or accepted where WORDS is "".
checks() {
    local name="$1" words="$2" count
    cat "$work/known.elisa" - > "$work/$name.elisa"
    "$ELISAC" -emit obj -o "$work/$name.o" "$work/$name.elisa" > "$work/out.txt" 2>&1 && status=0 || status=$?
    if [[ "$words" == "" ]]; then
        [[ "$status" == 0 ]] || fail "$name is refused: $(grep -v 'warning:' "$work/out.txt" | head -2 || true)"
        return
    fi
    count="$(grep -cF "$words" "$work/out.txt" || true)"
    [[ "$status" != 0 && "$count" -ge 1 ]] || fail "$name ends with $status and says \"$words\" $count times: $(grep -v 'warning:' "$work/out.txt" | head -2 || true)"
}

checks argument 'Blue' <<'PROGRAM'
def level(color: Color) -> i64:
    twice((match color:
        Color.Red: 1
        Color.Green: 2
    ))
PROGRAM
checks operand 'add a final _ arm' <<'PROGRAM'
def level(value: i64) -> i64:
    1 + (match value:
        1: 5
        2: 6
    )
PROGRAM
checks arm 'Blue' <<'PROGRAM'
def level(color: Color, value: i64) -> i64:
    match value:
        1:
            match color:
                Color.Red: 1
                Color.Green: 2
        _: 0
PROGRAM
checks field 'Blue' <<'PROGRAM'
def level(paint: Paint) -> i64:
    twice((match paint.color:
        Color.Red: 1
        Color.Green: 2
    ))
PROGRAM
checks payload 'Blue' <<'PROGRAM'
enum Wall:
    Bare
    Painted(color: Color)

def level(wall: Wall) -> i64:
    match wall:
        Wall.Bare: 0
        Wall.Painted(color):
            twice((match color:
                Color.Red: 1
                Color.Green: 2
            ))
PROGRAM
checks shadowed '' <<'PROGRAM'
def level(color: Color, value: i64) -> i64:
    match value, 1:
        color, 1:
            twice((match color:
                1: 5
                _: 6
            ))
        _, _: 0
PROGRAM
checks complete '' <<'PROGRAM'
def level(paint: Paint, value: i64) -> i64:
    twice((match paint.color:
        Color.Red: 1
        Color.Green: 2
        Color.Blue:
            match value:
                1: 5
                color: color
    ))
PROGRAM
echo "inner matches smoke OK: a match within an expression must have a value for everything"
