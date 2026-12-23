#!/usr/bin/env bash
# A slice of a fixed array that has a place of its own is a view of that place, not of a copy on
# the stack: a constant, one of a module, a row of one, and a fixed array that is an element of a
# caller's collection. The view is still right after the function that made it has returned.
# `.view()` and `.sview()` of an array that is not sliced are refused with the slice to write.
#
# Usage: test/parity/regions_and_memory/owned_regions/array_place_slice_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/array-place-slice.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "array place slice smoke FAIL: $1" >&2; exit 1; }

cat > "$work/program.elisa" <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

const VALUES: f64[4] = [1.0, 2.0, 3.0, 4.0]
const ROWS: f64[4][2] = [[9.0, 9.0, 9.0, 9.0], [1.0, 2.0, 3.0, 4.0]]
const BYTES: u8[4] = [97, 98, 99, 100]

module Inside:
    public:
        const VALUES: f64[4] = [5.0, 5.0, 0.0, 0.0]

struct Kept:
    values: view[f64]

struct Grid:
    rows: darray[f64[4]]
    fixed: f64[4][2]

def through(values: view[f64]) -> view[f64]:
    values

def whole() -> view[f64]:
    VALUES[:]

def part(first: usize) -> view[f64]:
    (VALUES)[first:3]

def of_module() -> view[f64]:
    Inside::VALUES[:]

def of_row(place: usize) -> view[f64] can[Abort.Panic]:
    ROWS[place][:]

def held() -> Kept:
    Kept{values: VALUES[:]}

def in_tuple() -> (values: view[f64], count: i64):
    (through(VALUES[:]), 4)

def chosen(first: bool) -> view[f64]:
    VALUES[:] if first else ROWS[0][:]

def text() -> sview:
    BYTES[:].sview()

def several() -> darray[view[f64]] can[Memory.Allocate]:
    [VALUES[place:4] for place in 0..<2]

def of_array(rows: darray[f64[4]]&, place: usize) -> view[f64] can[Abort.Panic]:
    rows[place][:]

def of_view(rows: view[f64[4]], place: usize) -> view[f64] can[Abort.Panic]:
    rows[place][:]

def of_field(grid: Grid&, place: usize) -> view[f64] can[Abort.Panic]:
    grid.rows[place][:]

def of_fixed(grid: Grid&, place: usize) -> view[f64] can[Abort.Panic]:
    grid.fixed[place][:]

def noise(count: usize) -> f64:
    for place in 0..<count |cells: f64[64] = [], total: f64 = 0.0| -> total:
        cells[place % 64] <- 7.0 * place.f64()
        total <- total + cells[(place * 3) % 64]

def total(values: view[f64]) -> f64:
    (sum + value for value in values with sum: f64 = 0.0)

def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        one: f64[4] = [1.0, 2.0, 3.0, 4.0]
        grid: Grid = Grid{rows: [one, one], fixed: [one, one]}
        first, second, third, fourth = whole(), part(1), of_module(), of_row(1)
        kept, pair, picked, letters, views = held(), in_tuple(), chosen(true), text(), several()
        fifth, sixth, seventh, eighth = of_array(&grid.rows, 1), of_view(grid.rows[:], 1), of_field(&grid, 1), of_fixed(&grid, 1)
        return 1 if noise(500) < 0.0
        return 2 if total(first) != 10.0
        return 3 if total(second) != 5.0
        return 4 if total(third) != 10.0
        return 5 if total(fourth) != 10.0
        return 6 if total(kept.values) != 10.0
        return 7 if total(pair.values) != 10.0
        return 8 if total(picked) != 10.0
        return 9 if letters != "abcd"
        return 10 if total(views[0]) != 10.0 or total(views[1]) != 9.0
        return 11 if total(fifth) != 10.0
        return 12 if total(sixth) != 10.0
        return 13 if total(seventh) != 10.0
        0 if total(eighth) == 10.0 else 14
PROGRAM
for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/program" "$work/program.elisa" > "$work/log" 2>&1 ||
    { grep -v warning "$work/log" >&2; fail "the program is refused at $level"; }
  status=0; "$work/program" || status=$?
  [ "$status" -eq 0 ] || fail "value $status is wrong at $level"
done

unsliced() {  # EXPRESSION WRITTEN
  cat > "$work/unsliced.elisa" <<PROGRAM
include "std:elisacore_runtime_prelude.elisa"

const VALUES: f64[4] = [1.0, 2.0, 3.0, 4.0]
const BYTES: u8[4] = [97, 98, 99, 100]

def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        values: f64[4] = VALUES
        text: darray[u8] = [97, 98]
        viewed = $1
        viewed.len.i64()
PROGRAM
  ! "$ELISAC" -emit check "$work/unsliced.elisa" > "$work/log" 2>&1 || fail "\`$1\` was accepted"
  grep -qF "$2" "$work/log" || { grep -v warning "$work/log" >&2; fail "\`$1\` is refused without \`$2\`"; }
}
unsliced 'VALUES.view()' 'values[:]'
unsliced 'values.view()' 'values[:]'
unsliced 'BYTES.sview()' 'values[:].sview()'
unsliced 'text.sview()' 'values[:].sview()'
echo "array place slice smoke PASS"
