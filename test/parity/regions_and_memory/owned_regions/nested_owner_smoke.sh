#!/usr/bin/env bash
# A struct that holds another struct, which owns a region: what grows or is replaced in there through
# the outer one, by a reference to either, is allocated in the region of the inner one and stays when
# the function ends.
#
# Usage: test/parity/regions_and_memory/owned_regions/nested_owner_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/nested-owner.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "nested owner smoke FAIL: $1" >&2; exit 1; }

cat > "$work/program.elisa" <<'PROGRAM'
include "std:collections.elisa"

struct Table:
    slots: mutable darray[i64]

struct Owned:
    memory: owned region
    table: mutable Table @memory

struct Holder:
    last: mutable Owned

struct Shelf:
    holder: mutable Holder

extern calloc(count: usize, size: usize) -> uintptr

def larger(slots: view[i64]) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    [slots[place % slots.len] for place in 0..<2 * slots.len]

def widen(table: mutable Table&) -> void can[Memory.Allocate, Abort.Panic]:
    table.slots <- larger(table.slots[:])

# Each changes the storage of the same owner in its own way.
def by_a_function(holder: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    widen(&holder.last.table)

def replaced(holder: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    holder.last.table.slots <- larger(holder.last.table.slots[:])

def pushed(holder: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    for _ in 0..<100 |holder|:
        holder.last.table.slots.push(7)

def two_deep(shelf: mutable Shelf&) -> void can[Memory.Allocate, Abort.Panic]:
    widen(&shelf.holder.last.table)
    for _ in 0..<100 |shelf|:
        shelf.holder.last.table.slots.push(7)

def begun() -> Owned can[Memory.Allocate, Abort.Panic]:
    region memory(4096)
    Owned{memory: move memory, table: Table{slots: [7 for _ in 0..<64]}}

def noise() -> i64 can[Memory.Allocate, Abort.Panic]:
    others: darray[i64] = [0 for _ in 0..<5000]
    others[4999]

def is_whole(table: Table&) -> bool can[Memory.Allocate, Abort.Panic]:
    noise() == 0 and not (any slot in table.slots where slot != 7)

def shelf_at(handle: uintptr) -> mutable Shelf& can[Unsafe.PointerCast]:
    requires handle != 0
    handle.cast[mutable Shelf&] can Unsafe.PointerCast

def opened() -> uintptr can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    address: uintptr = calloc(1, size_of(Shelf))
    assert address != 0
    _ =
        place: mutable Shelf& = shelf_at(address)
        place[0] <- Shelf{holder: Holder{last: begun()}}
    address

def changed(shelf: mutable Shelf&, way: i64) -> bool can[Memory.Allocate, Abort.Panic]:
    match way:
        0: by_a_function(&shelf.holder)
        1: replaced(&shelf.holder)
        2: pushed(&shelf.holder)
        _: two_deep(shelf)
    is_whole(&shelf.holder.last.table)

def changed_at(handle: uintptr, way: i64) -> bool can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    changed(shelf_at(handle), way)

def main() -> i64 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    handle: uintptr = opened()
    for turn in 0..<8:
        return turn + 1 if not changed_at(handle, turn % 4)
    local: mutable Shelf = Shelf{holder: Holder{last: begun()}}
    for turn in 0..<8 |local|:
        return turn + 11 if not changed(&local, turn % 4)
    0
PROGRAM
for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/program" "$work/program.elisa" > "$work/log" 2>&1 ||
    { grep -v warning: "$work/log" >&2; fail "does not build at $level"; }
  status=0; "$work/program" || status=$?
  [ "$status" -eq 0 ] || fail "exits with $status at $level"
done
echo "nested owner smoke PASS"
