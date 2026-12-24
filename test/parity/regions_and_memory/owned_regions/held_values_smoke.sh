#!/usr/bin/env bash
# What a holder keeps in the fields of a region it owns, where the value comes from outside Elisa.
# A caller in C or Python lends its values for the call, and nothing checks how long they last,
# so a function that it can call may not leave them in a holder that lasts longer, nor hand them
# on to a function that does. A clone it may. Callers in Elisa are checked where they call.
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

caller="but something in this value is only lent for the call"
own="but something in this value was made outside it and ends with the call"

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

export pymodule holders:
    class Keeper = Keeper
    fn made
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

export pymodule holders:
    class Holder = Holder
    fn put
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

export pymodule holders:
    class Holder = Holder
    fn filled
PROGRAM

# What the function itself makes outside the region is made where its caller says. C has no place
# to give, and of a value with two regions Python does not know which one takes it. A class value
# with one takes it along (python_modules/classes/pymodule_class_call_memory_smoke.sh).
refused made_before "$own" <<'PROGRAM'
struct Keeper:
    memory: owned region
    spare: owned region
    kept: mutable Row @memory

def made() -> Keeper can[Memory.Allocate, Abort.Panic]:
    row: Row = Row{items: counted(100)}
    region memory(4096)
    region spare(4096)
    Keeper{memory: move memory, spare: move spare, kept: row}

export pymodule holders:
    class Keeper = Keeper
    fn made
PROGRAM

# Functions that keep what they are given, which any caller in Elisa may use.
cat >> "$work/prelude" <<'PROGRAM'
struct Pair:
    first: mutable Holder
    second: mutable Holder

extern visit(call: fn(uintptr, Row&) -> void, holder: uintptr) -> void

def holding(items: darray[i64]) -> Holder can[Memory.Allocate, Abort.Panic]:
    region memory(4096)
    Holder{memory: move memory, numbers: items, row: Row{items: []}, rows: [], table: {}}

def keep(holder: mutable Holder&, items: darray[i64]) -> void can[Memory.Allocate, Abort.Panic]:
    holder.numbers <- items

def keep_first(pair: mutable Pair&, items: darray[i64]) -> void can[Memory.Allocate, Abort.Panic]:
    keep(&pair.first, items)

def holder_at(address: uintptr) -> mutable Holder& can[Unsafe.PointerCast]:
    address.cast[mutable Holder&] can Unsafe.PointerCast

PROGRAM

made_here="the holder that this call makes keeps something in its field \"numbers\" that ends with the call"
handed_on="this call keeps the value in field \"numbers\" of region \"memory\", but something in it is only lent for the call"

# refused_offer NAME MESSAGE EXPORT: the function on standard input, which EXPORT offers.
refused_offer() { { cat; printf '\n%b\n' "$3"; } | refused "$1" "$2"; }

refused_offer handed_to_maker "$made_here" 'export pymodule holders:\n    class Holder = Holder\n    fn made' <<'PROGRAM'
def made(given: darray[i64]) -> Holder can[Memory.Allocate, Abort.Panic]:
    holding(given)
PROGRAM
refused_offer made_for_maker "$made_here" 'export fn put_made(pair: mutable Pair&) -> void = put' <<'PROGRAM'
def made(count: i64) -> Holder can[Memory.Allocate, Abort.Panic]:
    holder: Holder = holding(counted(count))
    move holder

def put(pair: mutable Pair&) -> void can[Memory.Allocate, Abort.Panic]:
    pair.first <- made(100)
PROGRAM
refused_offer handed_to_keeper "$handed_on" 'export pymodule holders:\n    class Holder = Holder\n    fn put = Holders::put' <<'PROGRAM'
module Holders:
    def put(holder: mutable Holder&, given: darray[i64]) -> void can[Memory.Allocate, Abort.Panic]:
        keep(holder, given)
PROGRAM
refused_offer offered_by_a_wildcard "$caller" 'export pymodule holders:\n    class Holder = Holder\n    fn *' <<'PROGRAM'
def nothing() -> i64:
    0
PROGRAM
refused_offer kept_in_a_part "$handed_on" 'export fn put_first(pair: mutable Pair&, given: Row&) -> void = put' <<'PROGRAM'
def put(pair: mutable Pair&, given: Row&) -> void can[Memory.Allocate, Abort.Panic]:
    keep_first(pair, given.items)
PROGRAM
refused_offer moved_into_a_part "$made_here" 'export fn put_second(pair: mutable Pair&, given: Row&) -> void = put' <<'PROGRAM'
def put(pair: mutable Pair&, given: Row&) -> void can[Memory.Allocate, Abort.Panic]:
    pair.second <- holding(given.items)
PROGRAM
refused_offer kept_at_an_address "$handed_on" 'export fn put_at(holder: uintptr, given: Row&) -> void = put' <<'PROGRAM'
def put(holder: uintptr, given: Row&) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    keep(holder_at(holder), given.items)
PROGRAM
refused_offer kept_by_a_callback "$handed_on" '' <<'PROGRAM'
def called(holder: uintptr, given: Row&) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    place: mutable Holder& = holder_at(holder)
    keep(place, given.items)

def walk(holder: uintptr) -> void:
    visit(called, holder)
PROGRAM
refused_offer kept_by_a_table_for_c "$handed_on" '' <<'PROGRAM'
struct Visitor layout(c):
    call: fn(uintptr, Row&) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]

extern visit_by(visitor: Visitor&, holder: uintptr) -> void

def called(holder: uintptr, given: Row&) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    keep(holder_at(holder), given.items)

def walk(holder: uintptr) -> void:
    visitor: Visitor = Visitor{call: called}
    visit_by(&visitor, holder)
PROGRAM
refused_offer kept_under_a_symbol "$handed_on" '' <<'PROGRAM'
@link_name("put_items")
def put(holder: mutable Holder&, given: Row&) -> void can[Memory.Allocate, Abort.Panic]:
    keep(holder, given.items)
PROGRAM

# The advice of each message, in functions that C can call, and the same functions called from
# Elisa with values that they keep without a copy.
runs handed_on_safely <<'PROGRAM'
def made(given: Row&) -> Holder can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = holding(given.items)
    holder.numbers <- holder.numbers.clone()
    move holder

def put(holder: mutable Holder&, given: Row&) -> void can[Memory.Allocate, Abort.Panic]:
    keep(holder, given.items.clone())

def counted_in(given: Row&) -> i64 can[Memory.Allocate, Abort.Panic]:
    holder: Holder = holding(given.items)
    holder.numbers.count.i64()

export fn put_items(holder: mutable Holder&, given: Row&) -> void = put
export fn count_items(given: Row&) -> i64 = counted_in
export pymodule holders:
    class Holder = Holder
    fn made

def held_long() -> Holder can[Memory.Allocate, Abort.Panic]:
    row: Row = Row{items: counted(100)}
    made(&row)

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    from_outside: mutable Holder = held_long()
    return 1 if not scribble() or not good(&from_outside.numbers)
    put(&from_outside, &Row{items: counted(100)})
    return 2 if not scribble() or not good(&from_outside.numbers)
    inside: mutable Holder = holding(counted(100))
    return 3 if not scribble() or not good(&inside.numbers)
    keep(&inside, counted(100))
    return 4 if not scribble() or not good(&inside.numbers)
    0 if counted_in(&Row{items: counted(100)}) == 100 else 5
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

def kept_longer() -> Keeper can[Memory.Allocate, Abort.Panic]:
    row: Row = Row{items: counted(100)}
    made(&row)

export pymodule holders:
    class Keeper = Keeper
    class Holder = Holder
    fn made
    fn swapped
    fn put
    fn filled
    fn total_here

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
