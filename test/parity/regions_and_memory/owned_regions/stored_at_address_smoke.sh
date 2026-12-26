#!/usr/bin/env bash
# Storage at an address that no owner holds, which only a call or a cast leads to. What a function
# allocates may stay there only in the region of a parameter, and not in one that the function
# opens; what allocates nothing may always.
#
# Usage: test/parity/regions_and_memory/owned_regions/stored_at_address_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
SMOKE="stored at address smoke"
source "$(dirname -- "${BASH_SOURCE[0]}")/placement_programs.sh"

cat > "$work/outside" <<'PROGRAM'
extern calloc(count: usize, size: usize) -> uintptr

def holder_at(address: uintptr) -> mutable Holder& can[Unsafe.PointerCast]:
    address.cast[mutable Holder&] can Unsafe.PointerCast

def row_at(address: uintptr) -> mutable Row& can[Unsafe.PointerCast]:
    address.cast[mutable Row&] can Unsafe.PointerCast

def put_items(row: mutable Row&, items: darray[i64]) -> void:
    row.items <- items

def made_row(count: i64) -> Row can[Memory.Allocate, Abort.Panic]:
    Row{items: counted(count)}

PROGRAM

with_owner_outside() { cat "$work/outside" -; }

with_owner_outside <<'PROGRAM' | runs stored_at_address
def fill_at[@r](address: uintptr) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    items: darray[i64] @r = counted(100)
    row_at(address).items <- items

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    region memory(4096)
    address: uintptr = calloc(1, size_of(Row))
    row_at(address)[0] <- Row{items: []}
    fill_at[memory](address)
    return 1 if not scribble()
    row: Row& = row_at(address)
    0 if good(&row.items) else 2
PROGRAM

# An owner may stay there with what it holds. `Rows::made` leaves what it allocates to its caller,
# but `Holders::made` is the one called, whatever else has the name.
with_owner_outside <<'PROGRAM' | runs owner_stored_at_address
module Rows:
    public:
        def made() -> Row can[Memory.Allocate, Abort.Panic]:
            Row{items: counted(100)}

module Holders:
    public:
        def made() -> Holder can[Memory.Allocate, Abort.Panic]:
            region memory(4096)
            Holder{memory: move memory, numbers: [], row: Rows::made(), rows: [], table: {}}

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    made: uintptr = calloc(1, size_of(Holder))
    holder_at(made)[0] <- Holders::made()
    return 1 if not scribble()
    holder: Holder& = holder_at(made)
    0 if good(&holder.row.items) else 2
PROGRAM
with_owner_outside <<'PROGRAM' | refused lost_at_address 'is stored where only a call or a cast leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    row_at(calloc(1, size_of(Row)))[0] <- made_row(100)
    0
PROGRAM

with_owner_outside <<'PROGRAM' | refused lost_through_call 'is stored where only a call or a cast leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    row: mutable Row& = row_at(calloc(1, size_of(Row)))
    put_items(row, counted(100))
    0
PROGRAM

with_owner_outside <<'PROGRAM' | refused lost_in_opened_region 'is stored where only a call or a cast leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    region memory(4096)
    row_at(calloc(1, size_of(Row)))[0] <- made_row(100)
    destroy memory
    0
PROGRAM

# `kept_row` allocates nothing, but keeps what its caller allocates.
with_owner_outside <<'PROGRAM' | refused lost_with_parameter 'is stored where only a call or a cast leads'
def kept_row(row: Row) -> uintptr can[Abort.Panic, Unsafe.PointerCast]:
    address: uintptr = calloc(1, size_of(Row))
    row_at(address)[0] <- row
    address

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    0 if kept_row(made_row(100)) != 0 else 1
PROGRAM

# A generic function that shares its name with plain ones. `Rows::settled` and the function of the
# top level leave what they are given at an address, which says nothing of a call of the generic one.
with_owner_outside > "$work/shared_name" <<'PROGRAM'
def settled(row: Row) -> uintptr can[Abort.Panic, Unsafe.PointerCast]:
    address: uintptr = calloc(1, size_of(Row))
    row_at(address)[0] <- row
    address

module Rows:
    public:
        def settled(row: Row) -> uintptr can[Abort.Panic, Unsafe.PointerCast]:
            address: uintptr = calloc(1, size_of(Row))
            row_at(address)[0] <- row
            address

module Holders:
    public:
        def copied(row: Row) -> Holder can[Memory.Allocate, Abort.Panic]:
            region memory(4096)
            Holder{memory: move memory, numbers: [], row: Row{items: row.items.clone()}, rows: [], table: {}}

module Handles:
    public:
        def settled[T](value: T) -> uintptr can[Abort.Panic, Unsafe.PointerCast]:
            address: uintptr = calloc(1, size_of(T))
            place: mutable T& = address.cast[mutable T&]
            place[0] <- move value
            address

        def by_bare_name(count: i64) -> uintptr can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
            settled[Holder](Holders::copied(made_row(count)))

        def by_bare_name_alone(count: i64) -> uintptr can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
            settled(Holders::copied(made_row(count)))

PROGRAM
with_shared_name() { cat "$work/shared_name" -; }

with_shared_name <<'PROGRAM' | runs generic_beside_plain
def by_module(count: i64) -> uintptr can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    Handles::settled[Holder](Holders::copied(made_row(count)))

def by_module_alone(count: i64) -> uintptr can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    Handles::settled(Holders::copied(made_row(count)))

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    addresses: uintptr[4] = [by_module(100), by_module_alone(100), Handles::by_bare_name(100), Handles::by_bare_name_alone(100)]
    return 1 if not scribble()
    0 if (all address in addresses where good(&holder_at(address).row.items)) else 2
PROGRAM

with_shared_name <<'PROGRAM' | refused plain_beside_generic 'is stored where only a call or a cast leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    0 if Rows::settled(made_row(100)) != 0 else 1
PROGRAM

with_shared_name <<'PROGRAM' | refused top_level_beside_generic 'is stored where only a call or a cast leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    0 if settled(made_row(100)) != 0 else 1
PROGRAM

# The reference may also be made in the body, out of a number or of memory that a foreign function
# gave, or by a generic function, and the function that stores may be generic itself.
with_shared_name > "$work/addresses" <<'PROGRAM'
extern malloc(size: usize) -> void&?

def at[T](address: uintptr) -> mutable T& can[Unsafe.PointerCast]:
    address.cast[mutable T&]

def taking(row: Row) -> Holder:
    region memory(4096)
    Holder{memory: move memory, numbers: [], row: row, rows: [], table: {}}

module Owners:
    public:
        def settled(holder: Holder) -> uintptr can[Abort.Panic, Unsafe.PointerCast]:
            address: uintptr = calloc(1, size_of(Holder))
            at[Holder](address)[0] <- move holder
            address

module References:
    public:
        def settled[T](value: T) -> uintptr can[Abort.Panic, Unsafe.PointerCast]:
            address: uintptr = calloc(1, size_of(T))
            _ =
                place: mutable T& = at[T](address)
                place[0] <- move value
            address

PROGRAM
with_addresses() { cat "$work/addresses" -; }

with_addresses <<'PROGRAM' | refused lost_at_cast 'is stored where only a call or a cast leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    row: mutable Row& = calloc(1, size_of(Row)).cast[mutable Row&]
    row[0] <- made_row(100)
    0
PROGRAM

with_addresses <<'PROGRAM' | refused lost_in_foreign_memory 'is stored where only a call or a cast leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    memory: void& = get malloc(size_of(Row)) else panic("no memory")
    row: mutable Row& = memory.cast[mutable Row&]
    row[0] <- made_row(100)
    0
PROGRAM

with_addresses <<'PROGRAM' | refused lost_at_generic_reference 'is stored where only a call or a cast leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    at[Row](calloc(1, size_of(Row)))[0] <- made_row(100)
    0
PROGRAM

with_addresses <<'PROGRAM' | refused lost_through_generic 'is stored where only a call or a cast leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    0 if Handles::settled[Row](made_row(100)) != 0 else 1
PROGRAM

with_addresses <<'PROGRAM' | refused lost_through_two_generic 'is stored where only a call or a cast leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    0 if References::settled(made_row(100)) != 0 else 1
PROGRAM

# An owner keeps what it was given without a copy.
with_addresses <<'PROGRAM' | refused lost_in_owner 'is stored where only a call or a cast leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    0 if References::settled(taking(made_row(100))) != 0 else 1
PROGRAM

# One that copied it holds nothing of the caller, who may end what it allocated for the call.
with_addresses <<'PROGRAM' | runs copied_into_owner
def kept(count: i64) -> uintptr can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    Owners::settled(Holders::copied(made_row(count)))

def kept_by_generic(count: i64) -> uintptr can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    References::settled(Holders::copied(made_row(count)))

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    addresses: uintptr[2] = [kept(100), kept_by_generic(100)]
    _ = kept(200)
    return 1 if not scribble()
    0 if (all address in addresses where good(&holder_at(address).row.items)) else 2
PROGRAM

# A dictionary takes its table from the region of its holder, and its own `put` is none of the
# functions of that name that store a value at an address.
with_addresses <<'PROGRAM' | runs dictionary_beside_list
struct Index:
    heads: mutable dict[i64, i64]
    links: mutable darray[i64]

module Rows::Stored:
    public:
        def put(row: Row, address: uintptr, place: i64) -> void can[Abort.Panic, Unsafe.PointerCast]:
            row_at(address)[place] <- row

module Holders::Stored:
    public:
        def put(holder: Holder, address: uintptr, place: i64) -> void can[Abort.Panic, Unsafe.PointerCast]:
            at[Holder](address)[place] <- move holder

def indexed(points: view[i64]) -> Index can[Memory.Allocate, Abort.Panic]:
    index: mutable Index = Index{heads: {}, links: [0 for _ in points]}
    index.heads <- index.heads.reserve(points.len)
    for place, point in points.enumerate() |index| -> index:
        index.links[place] <- point
        index.heads <- index.heads.put(point, place.i64())

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    points: darray[i64] = counted(100)
    index: Index = indexed(points[:])
    return 1 if not scribble()
    0 if index.links.count == 100 and index.heads.count == 100 and good(&index.links) else 2
PROGRAM

# A block may open the region of what it hands over, and the holder may have a name there.
with_addresses <<'PROGRAM' | runs handed_over_from_block
struct Pair:
    numbers: mutable darray[i64]
    row: Row

struct PairHolder:
    memory: owned region
    pair: mutable Pair @memory

def pair_of(numbers: view[i64]) -> Pair can[Memory.Allocate, Abort.Panic]:
    Pair{numbers: numbers.clone(), row: Row{items: numbers.clone()}}

def handed_over(count: i64, addresses: mutable view[uintptr]) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    _ = |addresses|
        numbers: darray[i64] = counted(count)
        region memory(4096)
        addresses[0] <- References::settled[PairHolder](PairHolder{memory: move memory, pair: pair_of(numbers[:])})
    _ = |addresses|
        numbers: darray[i64] = counted(count)
        region memory(4096)
        holder: PairHolder = PairHolder{memory: move memory, pair: pair_of(numbers[:])}
        addresses[1] <- References::settled[PairHolder](move holder)
    kept: uintptr =
        numbers: darray[i64] = counted(count)
        region memory(4096)
        References::settled[PairHolder](PairHolder{memory: move memory, pair: pair_of(numbers[:])})
    addresses[2] <- kept

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    addresses: mutable uintptr[4] = [0, 0, 0, 0]
    handed_over(100, addresses[:])
    addresses[3] <-
        numbers: darray[i64] = counted(100)
        region memory(4096)
        holder: PairHolder = PairHolder{memory: move memory, pair: pair_of(numbers[:])}
        References::settled[PairHolder](move holder)
    return 1 if not scribble()
    0 if (all address in addresses where good(&at[PairHolder](address).pair.numbers) and good(&at[PairHolder](address).pair.row.items)) else 2
PROGRAM

# What is built after the holder took the region over is not in it.
with_addresses <<'PROGRAM' | refused lost_beside_holder 'lives in the region of an owner that ends'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    _ =
        region memory(4096)
        holder: Holder = Holder{memory: move memory, numbers: [], row: Row{items: []}, rows: [], table: {}}
        _ = References::settled[Holder](move holder)
        References::settled[Row](made_row(100))
    0
PROGRAM

# Whether a program has such places at all is asked of every function, each read as its own module
# sees it: the member of an implementation may use the private fields of its module. The library of
# the other programs has such a place, so that the search ends before it comes to theirs.
: > "$work/prelude"
runs private_field_of_implementation <<'PROGRAM'
include "std:operators.elisa"

module Sealed:
    public:
        struct Word:
            private:
                value: u64

        impl Shr for Word:
            def __rshift__(self: Word, count: u64) -> Word:
                Word{value: self.value >> (count & 63)}

        def word(value: u64) -> Word:
            Word{value: value}

        def shown(word: Word) -> u64:
            word.value

def main() -> i32 can[Abort.Panic]:
    0 if Sealed::shown(Sealed::word(80) >> 3) == 10 else 1
PROGRAM

echo "$SMOKE OK"
