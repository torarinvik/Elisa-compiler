#!/usr/bin/env bash
# A function that stores one parameter in another allocates nothing itself. What its caller passes
# belongs in the region of what keeps it, however many functions pass it on.
#
# Usage: test/parity/regions_and_memory/owned_regions/kept_parameter_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
SMOKE="kept parameter smoke"
source "$(dirname -- "${BASH_SOURCE[0]}")/placement_programs.sh"

# `store` fills a shelf that belongs to its caller's caller. The growing list of its own caller
# ends when that caller returns, and `scribble` reuses what was freed.
cat > "$work/shelf" <<'PROGRAM'
struct Shelf:
    numbers: mutable darray[i64]
    row: mutable Row
    rows: mutable darray[Row]

def empty() -> Shelf:
    Shelf{numbers: [], row: Row{items: []}, rows: []}

def put_numbers(shelf: mutable Shelf&, values: darray[i64]) -> void can[Memory.Allocate, Abort.Panic]:
    shelf.numbers <- values

PROGRAM
cat > "$work/check" <<'PROGRAM'

def through(shelf: mutable Shelf&) -> i64 can[Memory.Allocate, Abort.Panic]:
    list: mutable darray[i64] = []
    store(&list, shelf)
    list.count.i64()

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    shelf: mutable Shelf = empty()
    return 1 if through(&shelf) != 1 or not scribble()
    0 if kept(&shelf) else 2
PROGRAM
stores() { cat "$work/shelf" - "$work/check" | runs "$1"; }

stores fresh_argument <<'PROGRAM'
def store(list: mutable darray[i64]&, shelf: mutable Shelf&) -> void can[Memory.Allocate, Abort.Panic]:
    list.push(1)
    put_numbers(shelf, counted(100))

def kept(shelf: Shelf&) -> bool can[Abort.Panic]:
    good(&shelf.numbers)
PROGRAM

stores passed_on <<'PROGRAM'
def put_in_row(row: mutable Row&, values: darray[i64]) -> void can[Memory.Allocate, Abort.Panic]:
    row.items <- values

def put_everywhere(first: darray[i64], shelf: mutable Shelf&, second: darray[i64]) -> void can[Memory.Allocate, Abort.Panic]:
    put_numbers(values: first, shelf: shelf)
    put_in_row(&shelf.row, second)

def store(list: mutable darray[i64]&, shelf: mutable Shelf&) -> void can[Memory.Allocate, Abort.Panic]:
    list.push(1)
    put_everywhere(counted(100), shelf, counted(100))

def kept(shelf: Shelf&) -> bool can[Abort.Panic]:
    good(&shelf.numbers) and good(&shelf.row.items)
PROGRAM

# The reference that a call gives leads to what one of its arguments refers to.
stores chained <<'PROGRAM'
def with_numbers(shelf: mutable Shelf&, values: darray[i64]) -> mutable Shelf& can[Memory.Allocate, Abort.Panic]:
    shelf.numbers <- values
    shelf

def with_row(shelf: mutable Shelf&, row: Row) -> mutable Shelf& can[Memory.Allocate, Abort.Panic]:
    shelf.row <- row
    shelf

def store(list: mutable darray[i64]&, shelf: mutable Shelf&) -> void can[Memory.Allocate, Abort.Panic]:
    list.push(1)
    _ = shelf.with_numbers(counted(100)).with_row(Row{items: counted(100)})

def kept(shelf: Shelf&) -> bool can[Abort.Panic]:
    good(&shelf.numbers) and good(&shelf.row.items)
PROGRAM

# A type parameter may stand for something that holds storage.
stores generic <<'PROGRAM'
def put_value[T](place: mutable T&, value: T) -> void can[Memory.Allocate, Abort.Panic]:
    place[0] <- value

def store(list: mutable darray[i64]&, shelf: mutable Shelf&) -> void can[Memory.Allocate, Abort.Panic]:
    list.push(1)
    put_value(&shelf.row, Row{items: counted(100)})

def kept(shelf: Shelf&) -> bool can[Abort.Panic]:
    good(&shelf.row.items)
PROGRAM

stores generic_struct <<'PROGRAM'
struct Box[T]:
    value: mutable T

def put_in_box[T](box: mutable Box[T]&, value: T) -> void can[Memory.Allocate, Abort.Panic]:
    box.value <- value

def store(list: mutable darray[i64]&, shelf: mutable Shelf&) -> void can[Memory.Allocate, Abort.Panic]:
    list.push(1)
    box: mutable Box[Row] = Box[Row]{value: Row{items: []}}
    put_in_box(&box, Row{items: counted(100)})
    shelf.numbers <- box.value.items

def kept(shelf: Shelf&) -> bool can[Abort.Panic]:
    good(&shelf.numbers)
PROGRAM

stores element <<'PROGRAM'
def replace_items(row: mutable Row&, items: darray[i64]) -> void can[Memory.Allocate, Abort.Panic]:
    row.items <- items

def store(list: mutable darray[i64]&, shelf: mutable Shelf&) -> void can[Memory.Allocate, Abort.Panic]:
    list.push(1)
    shelf.rows.push(Row{items: []})
    replace_items(&shelf.rows[0], counted(100))

def kept(shelf: Shelf&) -> bool can[Abort.Panic]:
    good(&shelf.rows[0].items)
PROGRAM

# A struct passed by value is the function's own copy. What the copy grows by goes with the
# function, and the caller's struct stays as it was, also where both had room to grow.
runs struct_by_value <<'PROGRAM'
def summed(row: mutable Row, count: i64) -> i64 can[Abort.Panic]:
    row.items.push(5)
    for _ in 1..<count |row|:
        row.items.push(5)
    (sum + item for item in row.items with sum: i64 = 0)

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    row: mutable Row = Row{items: counted(97)}
    row.items.push(97)
    return 1 if summed(row, 1) != 97 * 98 / 2 + 5 or summed(row, 3000) != 97 * 98 / 2 + 15000
    return 2 if row.items.count != 98
    row.items.push(98)
    row.items.push(99)
    return 3 if not scribble()
    0 if good(&row.items) else 4
PROGRAM

echo "$SMOKE OK"
