#!/usr/bin/env bash
# A constant array lies in the program's read-only data, and a view of it lives as long as the
# program: of every element type, from a struct, a list, a global, a nested module, an array of
# structs or an array of arrays. In return no part of a constant is written: not by an assignment
# to an element, a field or a slice, not in `for mutable`, and not through a `mutable T&` or a
# `mutable view[T]`. A local that hides the constant, and a copy of it, are written as any other.
#
# Usage: test/parity/regions_and_memory/view_lifetimes/constant_views_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/constant-views.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "constant views smoke FAIL: $1" >&2; exit 1; }

# runs PROGRAM: it builds, and exits with 0, with and without optimisation.
runs() {
  local level status
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/program" "$1" > "$work/log" 2>&1 ||
      { grep -v warning "$work/log" >&2; fail "$(basename "$1") is refused at $level"; }
    status=0; "$work/program" || status=$?
    [ "$status" -eq 0 ] || fail "$(basename "$1") exits with $status at $level"
  done
}

runs "$ROOT/test/repro/enums_and_constants/constant_views.elisa"

# element ELEMENT FIRST SECOND: views of a constant with elements of that type.
element() {
  cat > "$work/$1.elisa" <<PROGRAM
include "std:elisacore_runtime_prelude.elisa"

const VALUES: $1[3] = [$2, $3, $2]

struct Kept:
    values: view[$1]

def kept() -> Kept:
    Kept{values: VALUES[:]}

def part() -> view[$1]:
    VALUES[1:3]

# Writes over the memory that a returned function had.
def noise(count: usize) -> i64:
    for place in 0..<count |cells: i64[64] = [], total: i64 = 0| -> total:
        cells[place % 64] <- 7 * place.i64()
        total <- total + cells[(place * 3) % 64]

def main() -> i64 can[Abort.Panic]:
    whole, last = kept(), part()
    return 1 if noise(500) < 0
    return 2 if whole.values.len != 3 or whole.values[0] != $2 or whole.values[1] != $3 or whole.values[2] != $2
    0 if last.len == 2 and last[0] == $3 and last[1] == $2 else 3
PROGRAM
  runs "$work/$1.elisa"
}
element i8 -7 5
element i16 -300 5
element i32 -70000 5
element i64 -5000000000 5
element isize -9 5
element u8 200 5
element u16 60000 5
element u32 4000000000 5
element u64 18000000000000000000 5
element usize 9 5
element f32 1.5 2.5
element f64 1.25 2.5
element bool true false
element sview '"one"' '"two"'

# attempt STATEMENTS [RETURNED]: writes a program that runs them, with a function that returns
# RETURNED as a `mutable i64&`.
attempt() {
  cat > "$work/attempt.elisa" <<PROGRAM
include "std:elisacore_runtime_prelude.elisa"

struct Shape:
    sides: i64[3]

struct Lender:
    values: mutable view[i64]

struct Pointer:
    place: mutable i64&

const WIDE: i64[4] = [10, 20, 30, 40]
const ROWS: i64[2][2] = [[1, 2], [3, 4]]
const ONE: Shape = Shape{sides: [7, 8, 9]}
const SHAPES: Shape[1] = [Shape{sides: [7, 8, 9]}]

module Inside:
    public:
        const DEEP: i64[2] = [11, 12]

def change(values: mutable view[i64]) -> void can[Abort.Panic]:
    values[0] <- 5

def alter(value: mutable i64&) -> void:
    value <- 5

def widen(shape: mutable Shape&) -> void:
    shape.sides[0] <- 9

def lent(other: mutable i64&) -> mutable i64&:
    ${2:-other}

def attempt() -> i64 can[Abort.Panic]:
$1
    WIDE[0]

def main() -> i64 can[Abort.Panic]:
    0 if attempt() == 10 and WIDE[0] == 10 and ROWS[1][0] == 3 and ONE.sides[0] == 7 else 1
PROGRAM
}

# refused MESSAGE STATEMENTS [RETURNED]
refused() {
  attempt "$2" "${3:-}"
  if "$ELISAC" -emit check "$work/attempt.elisa" > "$work/log" 2>&1; then fail "this is accepted: $2"; fi
  grep -qF "$1" "$work/log" || { grep -v warning "$work/log" >&2; fail "this is not refused with '$1': $2"; }
}

WRITTEN='cannot write to constant'
refused "$WRITTEN \"WIDE\"" '    WIDE[0] <- 1'
refused "$WRITTEN \"WIDE\"" '    WIDE[1] += 2'
refused "$WRITTEN \"WIDE\"" '    (WIDE)[0] <- 1'
refused "$WRITTEN \"WIDE\"" '    WIDE[0:2] <- [1, 2]'
refused "$WRITTEN \"WIDE\"" '    WIDE[:] <- [0 for _ in WIDE]'
refused "$WRITTEN \"WIDE\"" '    WIDE[:][0] <- 1'
refused "$WRITTEN \"WIDE\"" '    WIDE[0], WIDE[1] <- (3, 4)'
refused "$WRITTEN \"WIDE\"" $'    for mutable value in WIDE:\n        value <- 3'
refused "$WRITTEN \"WIDE\"" $'    for mutable value in WIDE[:]:\n        value <- 3'
refused "$WRITTEN \"WIDE\"" $'    total: i64 =\n        for place in 0..<4 |sum: i64 = 0| -> sum:\n            WIDE[place] <- 3\n            sum <- sum + 1'
refused "$WRITTEN \"ROWS\"" '    ROWS[1][0] <- 3'
refused "$WRITTEN \"ONE\"" '    ONE.sides[0] <- 3'
refused "$WRITTEN \"SHAPES\"" '    SHAPES[0].sides[1] <- 3'
refused "$WRITTEN \"DEEP\"" '    Inside::DEEP[0] <- 1'

LENT='a mutable reference cannot point into constant'
refused "$LENT \"WIDE\"" '    alter(&WIDE[0])'
refused "$LENT \"WIDE\"" '    alter(value: &WIDE[0])'
refused "$LENT \"WIDE\"" $'    place: mutable i64& = &WIDE[0]\n    place <- 3'
refused "$LENT \"WIDE\"" $'    kept: Pointer = Pointer{place: &WIDE[0]}\n    alter(kept.place)'
refused "$LENT \"WIDE\"" $'    other: mutable i64 = 1\n    alter(&WIDE[0] if other == 1 else &other)'
refused "$LENT \"WIDE\"" $'    other: mutable i64 = 1\n    kept: mutable Pointer = Pointer{place: &other}\n    kept.place <- &WIDE[0]'
refused "$LENT \"WIDE\"" $'    other: mutable i64 = 1\n    alter(lent(&other))' '&WIDE[0]'
refused "$LENT \"ONE\"" '    alter(&ONE.sides[1])'
refused "$LENT \"SHAPES\"" '    SHAPES[0].widen()'
refused "$LENT \"SHAPES\"" '    widen(&SHAPES[0])'
refused "$LENT \"DEEP\"" '    alter(&Inside::DEEP[1])'

READ_ONLY='expects mutable view[i64], got'
refused "$READ_ONLY" '    change(WIDE[:])'
refused "$READ_ONLY" '    change(Inside::DEEP[:])'
refused "$READ_ONLY" '    change(SHAPES[0].sides[:])'
refused "$READ_ONLY" $'    values: mutable view[i64] = WIDE[:]\n    values[0] <- 1'
refused "$READ_ONLY" $'    kept: Lender = Lender{values: WIDE[:]}\n    kept.values[0] <- 1'

for allowed in \
  $'    WIDE: mutable i64[2] = [10, 2]\n    WIDE[1] <- 3\n    alter(&WIDE[1])' \
  $'    other: mutable i64 = 1\n    alter(lent(&other))' \
  $'    copied: mutable i64[4] = WIDE\n    copied[0] <- 3\n    change(copied[:])' \
  $'    shape: mutable Shape = SHAPES[0]\n    shape.sides[0] <- 3\n    widen(&shape)'; do
  attempt "$allowed"
  runs "$work/attempt.elisa"
done
echo "constant views smoke PASS"
