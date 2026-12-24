#!/usr/bin/env bash
# A holder that owns a region keeps in the fields of that region only what stands there. A value
# whose arrays, views or references a caller made is refused in a holder that leaves the
# function: nothing says that they last as long as it does. A clone is not.
#
# Usage: test/parity/regions_and_memory/owned_regions/held_values_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
SMOKE="held values smoke"
source "$(dirname -- "${BASH_SOURCE[0]}")/placement_programs.sh"

cat >> "$work/prelude" <<'PROGRAM'
enum Shape:
    Nothing
    Rows(items: darray[i64])

enum Order:
    Rising
    Falling

struct Boxed[T]:
    value: mutable T

def same(row: Row) -> Row:
    row

def put_items(row: mutable Row&, items: darray[i64]) -> void:
    row.items <- items

def total(items: darray[i64]&) -> i64:
    (sum + item for item in items with sum: i64 = 0)

PROGRAM

caller="but something in this value lives in a region the caller provides"
own="but something in this value lives in storage that this function made outside it"

# refused_in NAME TYPE VALUE GIVEN: a literal that takes over its region is given VALUE for a field
# of TYPE by a function with the parameter GIVEN.
refused_in() {
  refused "$1" "field \"kept\" lives in region \"memory\", $caller" <<PROGRAM
struct Keeper:
    memory: owned region
    kept: mutable $2 @memory

def made($4) -> Keeper can[Memory.Allocate, Abort.Panic]:
    region memory(4096)
    Keeper{memory: move memory, kept: $3}

def main() -> i32:
    0
PROGRAM
}
refused_in array 'darray[i64]' given 'given: darray[i64]'
refused_in struct Row given 'given: Row'
refused_in reference 'Row&' given 'given: Row&'
refused_in built_struct Row 'Row{items: given}' 'given: darray[i64]'
refused_in optional 'Row?' given 'given: Row'
refused_in tuple '(items: darray[i64], count: i64)' '(given, 1)' 'given: darray[i64]'
refused_in payload Shape 'Shape.Rows(given)' 'given: darray[i64]'
refused_in generic 'Boxed[darray[i64]]' 'Boxed[darray[i64]]{value: given}' 'given: darray[i64]'
refused_in element 'darray[Row]' '[Row{items: given}]' 'given: darray[i64]'
refused_in result Row 'same(given)' 'given: Row'
refused_in choice Row 'given if given.items.count > 1 else Row{items: []}' 'given: Row'

# refused_store NAME STATEMENT GIVEN: STATEMENT stores the parameter GIVEN in a holder of the caller.
refused_store() {
  refused "$1" "lives in region \"memory\", $caller" <<PROGRAM
def put(holder: mutable Holder&, $3) -> void can[Memory.Allocate, Abort.Panic]:
    $2

def main() -> i32:
    0
PROGRAM
}
refused_store assignment 'holder.row <- given' 'given: Row'
refused_store deep_assignment 'holder.row.items <- given' 'given: darray[i64]'
refused_store copy_with_a_field 'holder.row <- Row{..holder.row, items: given}' 'given: darray[i64]'
refused_store fields_of_a_place $'holder.row with {\n        items <- given,\n    }' 'given: darray[i64]'
refused_store pushed 'holder.rows.push(given)' 'given: Row'
refused_store pushed_struct 'holder.rows.push(Row{items: given})' 'given: darray[i64]'
refused_store extended 'holder.rows.extend(given)' 'given: darray[Row]'
refused_store extended_written 'holder.rows.extend([given])' 'given: Row'
refused_store at_index 'holder.rows[0] <- given' 'given: Row'
refused_store in_a_slice 'holder.rows[0:1] <- given[0:1]' 'given: darray[Row]'
refused_store in_dictionary 'holder.table.put(1, given)' 'given: Row'
refused_store by_a_call 'put_items(&holder.row, given)' 'given: darray[i64]'
refused_store of_another_holder 'holder.row <- given.row' 'given: Holder&'

refused in_a_returned_holder "field \"row\" lives in region \"memory\", $caller" <<'PROGRAM'
def filled(given: Row) -> Holder can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = opened()
    holder.row <- given
    move holder

def main() -> i32:
    0
PROGRAM

# What the function itself makes outside the region ends with it, or with a region of its caller.
refused made_before "$own" <<'PROGRAM'
struct Keeper:
    memory: owned region
    kept: mutable Row @memory

def made() -> Keeper can[Memory.Allocate, Abort.Panic]:
    row: Row = Row{items: counted(100)}
    region memory(4096)
    Keeper{memory: move memory, kept: row}

def main() -> i32:
    0
PROGRAM

# Clones, what is built in the region, what another field of the holder has, and what a holder
# keeps that ends with the function.
runs kept <<'PROGRAM'
struct Keeper:
    memory: owned region
    kept: mutable Row @memory
    other: mutable Row @memory
    items: mutable darray[i64] @memory
    orders: mutable darray[Order] @memory

# An enum without payloads refers to nothing, and storing into a slice copies the numbers.
def order(keeper: mutable Keeper&, order: Order, items: view[i64]) -> void can[Memory.Allocate, Abort.Panic]:
    keeper.orders.push(order)
    keeper.items[0:items.len] <- items

def made(given: Row&) -> Keeper can[Memory.Allocate, Abort.Panic]:
    region memory(4096)
    Keeper{memory: move memory, kept: given.clone(), other: Row{items: [item for item in given.items]}, items: given.items.clone(), orders: []}

# A region parameter that is called like an ordinary field is not the struct's own.
struct Lent[source]:
    source: i64
    items: mutable darray[i64] @source

def lent[@region](items: darray[i64] @region) -> Lent[region]:
    Lent[region]{source: 1, items: items}

def swapped(keeper: mutable Keeper&) -> void:
    keeper.kept <- keeper.other

def put(holder: mutable Holder&, given: Row&) -> void can[Memory.Allocate, Abort.Panic]:
    holder.row <- given.clone()
    holder.rows.push(given.clone())
    holder.rows.extend([Row{items: given.items.clone()}])
    holder.table.put(1, given.clone())

def filled() -> Holder can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = opened()
    holder.row.items <- counted(100)
    move holder

def total_here(given: Row) -> i64 can[Memory.Allocate, Abort.Panic]:
    region memory(4096)
    keeper: Keeper = Keeper{memory: move memory, kept: given, other: given, items: [], orders: []}
    total(&keeper.kept.items)

# The region of the row ends before the keeper does.
def kept_longer() -> Keeper can[Memory.Allocate, Abort.Panic]:
    region short(4096):
        row: Row = Row{items: counted(100)}
        return made(&row)

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    keeper: mutable Keeper = kept_longer()
    return 1 if not scribble() or not good(&keeper.kept.items) or not good(&keeper.items)
    swapped(&keeper)
    order(&keeper, Order.Falling, keeper.kept.items[0:3])
    return 2 if not good(&keeper.kept.items)
    holder: mutable Holder = opened()
    region short(4096):
        row: Row = Row{items: counted(100)}
        put(&holder, &row)
    return 3 if not scribble() or not good(&holder.row.items) or not good(&holder.rows[1].items)
    return 4 if (get holder.table.get(1) else return 5).items.count != 100
    return 6 if not good(&filled().row.items)
    return 8 if not good(&lent(counted(100)).items)
    return 7 if total_here(Row{items: counted(100)}) != 4950
    0
PROGRAM
echo "$SMOKE OK"
