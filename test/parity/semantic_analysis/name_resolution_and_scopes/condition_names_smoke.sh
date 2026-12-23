#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `known if found() is known else 7`: the branch reads the name its condition binds, also where a name
# declared outside is spelled alike. The type of the whole conditional was read with the outer name:
# an optional opened under its own name gave invalid IR, and `known: u32` made an opened `-2` a `u32`.
# Without an outer name it had no type, so a local without one, `level = known if ...`, was declined.
#
# Usage: test/parity/semantic_analysis/name_resolution_and_scopes/condition_names_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/condition-names.XXXXXX")"
trap 'rm -rf "$work"' EXIT

run() {
  if ! "$ELISAC" -emit obj -o "$work/$1.o" "$work/$1.elisa" > "$work/out.txt" 2>&1; then
    echo "condition names smoke FAIL: $1 rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)" >&2
    exit 1
  fi
  cc $ELISA_LINK_EXE_FLAGS "$work/$1.o" "$RUNTIME" -o "$work/$1"
  "$work/$1" || { echo "condition names smoke FAIL: $1 exited $?" >&2; exit 1; }
}

cat > "$work/own_name.elisa" <<'EOF'
struct Pair:
    first: i64
    second: i64
def found(place: usize) -> usize?:
    return null if place > 3
    place
def pair_of(place: i64) -> Pair?:
    return null if place > 3
    Pair{first: place, second: place + 1}
def flag_of(place: i64) -> bool?:
    return null if place > 3
    place == 2
def small_of(place: i64) -> u8?:
    return null if place > 3
    place.u8()
def plain(place: usize) -> usize:
    known = found(place)
    known if known is known else 7
def of_pair(place: i64) -> i64:
    known = pair_of(place)
    known.second if known is known else 7
def of_flag(place: i64) -> i64:
    known = flag_of(place)
    (1 if known else 2) if known is known else 7
def of_small(place: i64) -> i64:
    known = small_of(place)
    known.i64() if known is known else 7
def in_statement(place: usize) -> usize:
    known = found(place)
    if known is known:
        return known + 1
    7
def in_sum(place: usize) -> usize:
    known = found(place)
    (known if known is known else 7) + 1
def compared(place: usize) -> i32:
    known = found(place)
    1 if (known if known is known else 7) == 2 else 0
def after(place: usize) -> usize:
    known = found(place)
    first: usize = known if known is known else 7
    second: usize = known if known is known else 8
    first * 10 + second
def level_of(value: f64) -> f64?:
    value if value > 0.0 else null
def named_fraction(value: f64) -> f64:
    level = opened if level_of(value) is opened else 0.0
    level
def named_pair(place: i64) -> i64:
    chosen = opened if pair_of(place) is opened else Pair{first: 7, second: 8}
    chosen.second
def named_small(place: i64) -> i64:
    chosen = opened if small_of(place) is opened else 7
    chosen.i64()
def main() -> i32:
    return 1 if plain(2) != 2 or plain(9) != 7
    return 2 if of_pair(2) != 3 or of_pair(9) != 7
    return 3 if of_flag(2) != 1 or of_flag(1) != 2 or of_flag(9) != 7
    return 4 if of_small(2) != 2 or of_small(9) != 7
    return 5 if in_statement(2) != 3 or in_statement(9) != 7
    return 6 if in_sum(2) != 3 or in_sum(9) != 8
    return 7 if compared(2) != 1 or compared(9) != 0
    return 8 if after(2) != 22 or after(9) != 78
    return 9 if named_fraction(2.5) != 2.5 or named_fraction(-1.0) != 0.0
    return 10 if named_pair(2) != 3 or named_pair(9) != 8
    return 11 if named_small(2) != 2 or named_small(9) != 7
    0
EOF
run own_name

cat > "$work/other_type.elisa" <<'EOF'
def signed_of(place: i64) -> i32?:
    return null if place > 3
    -2
def whole_of(place: i64) -> i64?:
    return null if place > 3
    -2
def number_of(place: i64) -> f64?:
    return null if place > 3
    2.5
def sign(known: u32) -> i64:
    (known if signed_of(1) is known else 7).i64()
def below(known: u32) -> i32:
    1 if (known if signed_of(1) is known else 7) < 0 else 0
def divided(known: u32) -> i64:
    ((known if signed_of(1) is known else 7) / 2).i64()
def wide(known: u8) -> i64:
    (known if whole_of(1) is known else 7).i64()
def real(known: i64) -> f64:
    (known if number_of(1) is known else 7.0).f64()
def main() -> i32:
    a: i32 = 0 if sign(5) == -2 else 1
    b: i32 = 0 if below(5) == 1 else 2
    c: i32 = 0 if divided(5) == -1 else 4
    d: i32 = 0 if wide(5) == -2 else 8
    e: i32 = 0 if real(5) == 2.5 else 16
    a + b + c + d + e
EOF
run other_type

cat > "$work/patterns.elisa" <<'EOF'
enum Shape:
    Round(i32)
    Square(i64, f64)
    Empty
struct Point:
    across: i32
    down: f64
def round() -> Shape:
    Shape.Round(-2)
def square() -> Shape:
    Shape.Square(-3, 2.5)
def point() -> Point:
    Point{across: -4, down: 1.5}
def maybe(there: bool) -> Shape?:
    return null if not there
    Shape.Round(-6)
def pair(there: bool) -> i32?:
    return null if not there
    -7
def one(known: u32) -> i64:
    (known if round() is Shape.Round(known) else 7).i64()
def two(known: u8) -> i64:
    (known if square() is Shape.Square(known, other) else 7).i64()
def second(known: i64) -> f64:
    (known if square() is Shape.Square(_, known) else 7.0).f64()
def of_struct(known: u32) -> i64:
    (known if point() is Point{across: known, down: _} else 7).i64()
def of_named(known: i64) -> f64:
    (known if point() is Point(across: _, down: known) else 7.0).f64()
def of_optional(known: u32) -> i64:
    (known if maybe(true) is Shape.Round(known) else 7).i64()
def both(known: u32) -> i64:
    (known if pair(true) is first and pair(true) is known and first < 0 else 7).i64()
def nested(known: u32) -> i64:
    ((known if known < 0 else 1) if pair(true) is known else 7).i64()
def other_branch(known: u32) -> i64:
    (7 if pair(false) is seven else known).i64()
def outside(known: u32) -> i64:
    first = (known if pair(true) is known else 7).i64()
    first + known.i64()
def main() -> i32:
    return 1 if one(5) != -2
    return 2 if two(5) != -3
    return 3 if second(5) != 2.5
    return 4 if of_struct(5) != -4
    return 5 if of_named(5) != 1.5
    return 6 if of_optional(5) != -6
    return 7 if both(5) != -7
    return 8 if nested(5) != -7
    return 9 if other_branch(4000000000) != 4000000000
    return 10 if outside(5) != -2
    0
EOF
run patterns

echo "condition names smoke OK"
