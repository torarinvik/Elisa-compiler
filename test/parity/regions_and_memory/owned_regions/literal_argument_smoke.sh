#!/usr/bin/env bash
# A `darray`, `dict` or `set` literal, or a comprehension, that is written as an argument needs no
# name of its own. It is built in the region of the function that the call is written in. Where the
# callee hands it on in its result or stores it, it is built where that is kept.
#
# Usage: test/parity/regions_and_memory/owned_regions/literal_argument_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
SMOKE="literal argument smoke"
source "$(dirname -- "${BASH_SOURCE[0]}")/placement_programs.sh"

cat >> "$work/prelude" <<'PROGRAM'
def total(values: darray[i64]) -> i64:
    (sum + value for value in values with sum: i64 = 0)

def lent(values: darray[i64]&) -> i64:
    (sum + value for value in values with sum: i64 = 0)

def looked(table: dict[i64, i64]) -> i64 can[Memory.Allocate, Abort.Panic]:
    get table[2] else 0

def members(numbers: set[i64]) -> i64:
    numbers.count.i64()

def same(values: darray[i64]) -> darray[i64]:
    values

def row_of(values: darray[i64]) -> Row:
    Row{items: values}

def keep(row: mutable Row&, values: darray[i64]) -> void:
    row.items <- values

def is_kept(values: darray[i64]&) -> bool can[Memory.Allocate, Abort.Panic]:
    scribble() and values.count == 3 and values[0] == 1 and values[1] == 2 and values[2] == 3

def size(values: darray[i64]) -> i64:
    values.count.i64()

module Sums:
    public:
        def last(values: darray[i64]) -> i64 can[Abort.Panic]:
            values[values.count - 1]

PROGRAM

# The callee only reads the literal.
runs read <<'PROGRAM'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    return 1 if total([1, 2, 3]) != 6
    return 2 if lent([1, 2, 3]) != 6
    return 3 if looked({1: 5, 2: 6}) != 6
    return 4 if members({1, 2, 3}) != 3
    return 5 if total([index + 1 for index in 0..<3]) != 6
    return 6 if total([1, 2, 3] if scribble() else [4, 5, 6]) != 6
    return 7 if total([1, 2, 3]) + total([4, 5, 6]) != 21
    return 8 if Sums::last([1, 2, 3]) != 3
    return 10 if size([row + column for row in 0..<2 for column in 0..<2]) != 4
    return 11 if total([index + 1 for index in 0..<3] if scribble() else []) != 6
    repeated: i64 = for round in 0..<3000 |sum: i64 = 0| -> sum:
        sum += total([round.i64(), 1])
    return 9 if repeated != 4501500
    0
PROGRAM

# The callee hands it on, to a local, to a result or to what a parameter names.
runs handed_on <<'PROGRAM'
def given_back() -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    same([1, 2, 3])

def given_back_in_a_struct() -> Row can[Memory.Allocate, Abort.Panic]:
    row_of([index + 1 for index in 0..<3])

def stored(row: mutable Row&) -> void can[Memory.Allocate, Abort.Panic]:
    keep(row, [1, 2, 3])

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    local: darray[i64] = same([1, 2, 3])
    return 1 if not is_kept(&local)
    result: darray[i64] = given_back()
    return 2 if not is_kept(&result)
    held: Row = given_back_in_a_struct()
    return 3 if not is_kept(&held.items)
    row: mutable Row = Row{items: []}
    stored(&row)
    return 4 if not is_kept(&row.items)
    0
PROGRAM

# A generic parameter, a borrowed comprehension and a receiver say no container to build.
for argument in 'any_value([index for index in 0..<3])' 'lent(&[index for index in 0..<3])' '[index for index in 0..<3].count.i64()'; do
  refused no_container 'comprehension has no region to allocate in' <<PROGRAM
def any_value[T](value: T) -> i64:
    1

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    $argument
PROGRAM
done

echo "$SMOKE OK: 11 literals read by the callee, 4 handed on, 3 forms without a container refused"
