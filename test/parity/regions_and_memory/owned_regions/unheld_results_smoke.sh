#!/usr/bin/env bash
# A result that no local holds ends with the function that asked for it. A view of it, a view of
# a part of it or of a copy, and anything that holds such a view, may not be returned.
#
# Usage: test/parity/regions_and_memory/owned_regions/unheld_results_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/unheld-results.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "unheld results smoke FAIL: $1" >&2; exit 1; }

cat > "$work/prelude" <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

struct Table:
    rows: darray[i64]

struct Part:
    rows: view[i64]

struct Read[T]:
    value: T
    next: usize

type SameTable = Table
type MaybeTable = SameTable?
type Rows = view[i64]

struct Shelf:
    table: SameTable

def made(first: i64) -> darray[i64] can[Memory.Allocate]:
    [first, 2, 3]

def table_of(first: i64) -> Table can[Memory.Allocate]:
    Table{rows: [first, 2, 3]}

def text_of(first: u8) -> darray[u8] can[Memory.Allocate]:
    [first, 98, 99]

def all_rows(table: Table&) -> view[i64]:
    table.rows[:]

def start(rows: view[i64]) -> view[i64] can[Abort.Panic]:
    rows[0:2]

PROGRAM

# refused NAME TYPE BODY: a function that returns BODY, of TYPE, is refused for the storage it views.
refused() {
  { cat "$work/prelude"
    printf 'def wrong(first: i64, given: view[i64]) -> %s can[Memory.Allocate, Abort.Panic]:\n    %s\n\ndef main() -> i64:\n    0\n' "$2" "$3"
  } > "$work/$1.elisa"
  ! "$ELISAC" -emit check "$work/$1.elisa" > "$work/log" 2>&1 || fail "$1 was accepted"
  grep -v warning "$work/log" | grep -q 'elisa:3[0-9]\|elisa:4[0-9]' || { cat "$work/log" >&2; fail "$1 is refused elsewhere"; }
  grep -q 'region\|storage' "$work/log" || { cat "$work/log" >&2; fail "$1 is refused for another reason"; }
}

refused slice 'view[i64]' 'made(first)[:]'
refused part 'view[i64]' 'made(first)[0:2]'
refused view_method 'view[i64]' 'made(first).view()'
refused view_function 'view[i64]' 'darray_view[i64](made(first))'
refused text 'sview' 'text_of(97)[:].sview()'
refused field 'view[i64]' 'table_of(first).rows[:]'
refused method 'view[i64]' 'table_of(first).all_rows()'
refused argument 'view[i64]' 'start(made(first)[:])'
refused lent 'view[i64]' 'all_rows(&table_of(first))'
refused choice 'view[i64]' 'made(first)[:] if first > 0 else given'
refused block 'view[i64]' $'part: view[i64] =\n        more: i64 = first\n        made(more)[:]\n    part'
refused early 'view[i64]' $'return made(first)[:] if first == 1\n    given'
refused arm 'view[i64]' $'match first:\n        1: made(first)[:]\n        _: given'
refused loop 'view[i64]' $'for _ in 0..<2 |part: view[i64] = given| -> part:\n        part <- made(first)[:]'
refused tuple '(part: view[i64], count: i64)' '(part: made(first)[:], count: 1)'
refused struct 'Part' 'Part{rows: made(first)[:]}'
refused optional 'view[i64]?' $'return null if first == 0\n    made(first)[:]'
refused literal 'view[i64]' '[first, 2, 3][:]'
refused generic 'Read[view[i64]]' 'Read[view[i64]]{value: made(first)[:], next: 1}'
refused copy 'view[i64]' 'given.clone()[:]'
refused aliased 'Rows' 'made(first)[:]'

{ cat "$work/prelude"
  cat <<'PROGRAM'
def of_parameter(table: Table&) -> view[i64] can[Abort.Panic]:
    start(table.all_rows())

def second(first: i64) -> i64 can[Memory.Allocate, Abort.Panic]:
    start(made(first)[:])[1]

def copied(first: i64) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    made(first)[0:2].clone()

def field(first: i64) -> darray[i64] can[Memory.Allocate]:
    table_of(first).rows

# A generic struct owns what its argument does, and hands it to the caller.
def read_in_loop(first: i64) -> Read[darray[i64]] can[Memory.Allocate, Abort.Panic]:
    for row in 0..<3 |values: mutable darray[i64] = [], next: mutable usize = 0| -> Read[darray[i64]]{value: values, next: next}:
        values.push(first + row)
        next <- next + 1

def read_optional(first: i64) -> Read[darray[i64]?] can[Memory.Allocate, Abort.Panic]:
    values: mutable darray[i64] = made(first)
    values.push(9)
    Read[darray[i64]?]{value: values, next: 1}

def read_table(first: i64) -> Read[Table] can[Memory.Allocate, Abort.Panic]:
    values: darray[i64] = made(first)
    Read[Table]{value: Table{rows: values}, next: 1}

# An alias owns what the type it stands for does.
def same_table(first: i64) -> SameTable can[Memory.Allocate]:
    return Table{rows: [first, 2, 3]}

def maybe_table(first: i64) -> MaybeTable can[Memory.Allocate]:
    return null if first == 0
    return Table{rows: [first, 2, 3]}

def shelf(first: i64) -> Shelf can[Memory.Allocate]:
    return Shelf{table: Table{rows: [first, 2, 3]}}

def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        same: SameTable = same_table(11)
        filled: Shelf = shelf(12)
        maybe: MaybeTable = maybe_table(13)
        third: i64 = found.rows[0] if maybe is found else 0
        looped: Read[darray[i64]] = read_in_loop(3)
        optional: Read[darray[i64]?] = read_optional(4)
        nested: Read[Table] = read_table(8)
        table: Table = table_of(5)
        kept: darray[i64] = copied(6)
        rows: darray[i64] = field(7)
        other: darray[i64] = [77 for _ in 0..<100]
        return 2 if looped.value[2] != 5 or looped.next != 3 or nested.value.rows[0] != 8
        number: i64 = values[3] if optional.value is values else 0
        return 3 if number != 9
        return 4 if same.rows[0] != 11 or filled.table.rows[0] != 12 or third != 13
        0 if of_parameter(&table)[0] == 5 and second(4) == 2 and kept[0] == 6 and rows[0] == 7 and other[0] == 77 else 1
PROGRAM
} > "$work/right.elisa"
"$ELISAC" -emit exe -o "$work/right" "$work/right.elisa" > "$work/log" 2>&1 ||
  { grep -v warning "$work/log" >&2; fail "views of what is held are refused"; }
"$work/right" || fail "views of what is held are wrong"
echo "unheld results smoke PASS"
