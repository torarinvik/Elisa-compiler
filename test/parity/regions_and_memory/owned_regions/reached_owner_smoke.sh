#!/usr/bin/env bash
# Owners and other storage that only a call leads to, such as what C code keeps at an address:
# what grows or is stored there is built in the owner's region, read from the owner itself, and
# what would be freed when the function returns is refused.
#
# Usage: test/parity/regions_and_memory/owned_regions/reached_owner_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
SMOKE="reached owner smoke"
source "$(dirname -- "${BASH_SOURCE[0]}")/placement_programs.sh"

# An owner outside every function: a call gives the reference to it, from an address. What
# grows or is stored through the reference, or through one to a part of the owner, belongs in
# the owner's region, which is read from the owner itself.
cat > "$work/outside" <<'PROGRAM'
extern calloc(count: usize, size: usize) -> uintptr

def holder_at(address: uintptr) -> mutable Holder& can[Unsafe.PointerCast]:
    address.cast[mutable Holder&] can Unsafe.PointerCast

def itself(holder: mutable Holder&) -> mutable Holder&:
    holder

def placed() -> uintptr can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    address = calloc(1, size_of(Holder))
    _ =
        place: mutable Holder& = holder_at(address)
        place[0] <- move opened()
    address

def filled(numbers: mutable darray[i64]&) -> void can[Memory.Allocate, Abort.Panic]:
    for index in 0..<100 |numbers|:
        numbers.push(index)

def filled_row(row: mutable Row&) -> void can[Memory.Allocate, Abort.Panic]:
    filled(&row.items)

def extended[T](values: mutable darray[T]&, value: T) -> void can[Memory.Allocate, Abort.Panic]:
    while values.count < 50 |values, value|:
        values.push(value)

PROGRAM
with_owner_outside() { cat "$work/outside" -; }

with_owner_outside <<'PROGRAM' | runs owner_outside
def grown_at(address: uintptr) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    filled(&holder_at(address).numbers)
    filled_row(&holder_at(address).row)
    for _ in 0..<50:
        holder_at(address).rows.push(Row{items: []})
    extended(&itself(holder_at(address)).rows, Row{items: []})

def stored_at(address: uintptr) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    holder: mutable Holder& = holder_at(address)
    holder.numbers <- counted(100)
    holder.row <- Row{items: counted(100)}
    items: darray[i64] = counted(100)
    holder.rows.push(Row{items: items})

def parts_at(address: uintptr) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast, Unsafe.Alias, Global{Read,Write}]:
    numbers: mutable darray[i64]& = &holder_at(address).numbers
    filled(numbers) can Global{Read,Write}
    holder: mutable Holder& = holder_at(address)
    row: mutable Row& = &holder.row
    filled_row(row)

def parts_of(holder: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic, Unsafe.Alias]:
    numbers: mutable darray[i64]& = &holder.numbers
    filled(numbers)
    filled_row(&itself(holder).row)

def through(address: uintptr) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast, Unsafe.Alias]:
    parts_of(holder_at(address))

def filled_well(address: uintptr) -> bool can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    return false if not scribble()
    holder: Holder& = holder_at(address)
    good(&holder.numbers) and good(&holder.row.items)

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast, Unsafe.Alias, Global{Read,Write}]:
    grown: uintptr = placed()
    grown_at(grown)
    return 1 if not filled_well(grown) or holder_at(grown).rows.count != 50
    stored: uintptr = placed()
    stored_at(stored)
    holder: Holder& = holder_at(stored)
    return 2 if not filled_well(stored) or not good(&holder.rows[0].items)
    in_parts: uintptr = placed()
    parts_at(in_parts) can Global{Read,Write}
    return 3 if not filled_well(in_parts)
    lent: uintptr = placed()
    through(lent)
    return 4 if not filled_well(lent)
    0
PROGRAM

# A function that passes on a part of the owner, and that can fail.
with_owner_outside <<'PROGRAM' | runs part_filled
def added(row: mutable Row&, value: i64) -> void can[Memory.Allocate, Abort.Panic]:
    row.items.push(value)

def learned(row: mutable Row&, values: view[i64]) -> void error[Bad] can[Memory.Allocate, Abort.Panic]:
    raise Bad.Worse if values.len == 0
    for value in values |row|:
        added(row, value)

def learned_at(address: uintptr, values: view[i64]) -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    catch learned(&holder_at(address).row, values):
        _: 0
        error _: 1

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    address: uintptr = placed()
    values: darray[i64] = counted(100)
    return 1 if learned_at(address, values[:]) != 0 or not scribble()
    0 if good(&holder_at(address).row.items) else 2
PROGRAM

# What an owner holds grows in its own region, so it may be handed on whatever its address was read
# from. `team` has no region of its own.
with_owner_outside <<'PROGRAM' | runs owners_by_address
struct Team:
    holders: view[uintptr]

def filled_holder(holder: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    filled(&holder.numbers)
    filled_row(&holder.row)

def all_filled(team: Team&) -> void can[Memory.Allocate, Memory.Release, Abort.Panic, Unsafe.PointerCast]:
    region scratch:
        order: darray[i64] = [at.i64() for at in 0..<team.holders.len]
        for at in order:
            filled_holder(holder_at(team.holders[at]))

def main() -> i32 can[Memory.Allocate, Memory.Release, Abort.Panic, Unsafe.PointerCast]:
    addresses: uintptr[2] = [placed(), placed()]
    team: Team = Team{holders: addresses[:]}
    all_filled(&team)
    return 1 if not scribble()
    0 if (all address in addresses where good(&holder_at(address).numbers) and good(&holder_at(address).row.items)) else 2
PROGRAM

# A method of a dictionary or a set that a call leads to changes the one that the owner holds.
runs tables_outside <<'PROGRAM'
struct Index:
    memory: owned region
    places: mutable dict[i64, i64] @memory
    members: mutable set[i64] @memory

def itself(index: mutable Index&) -> mutable Index&:
    index

def entered(index: mutable Index&) -> void can[Memory.Allocate, Abort.Panic]:
    for key in 0..<100 |index|:
        itself(index).places.put(key, key * 2)
        itself(index).members.add(key)

def doubled(places: dict[i64, i64]&, key: i64) -> bool can[Memory.Allocate, Abort.Panic]:
    if places.get(key) is place:
        return place == key * 2
    false

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    region memory(4096)
    index: mutable Index = Index{memory: move memory, places: {}, members: {}}
    entered(&index)
    return 1 if not scribble()
    0 if (all key in 0..<100 where doubled(&index.places, key) and index.members.contains(key)) else 2
PROGRAM

# In a `region` block too, a reference that a call gives may go to a function that grows nothing.
with_owner_outside <<'PROGRAM' | runs passed_on_in_region
def perhaps_at(address: uintptr) -> mutable Holder&? can[Unsafe.PointerCast]:
    return null if address == 0
    holder_at(address)

def noted(holder: mutable Holder&, value: i64) -> usize can[Abort.Panic]:
    holder.numbers[0] <- value
    holder.numbers.count

def copied(holder: mutable Holder&) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    holder.numbers.clone()

def used(address: uintptr) -> bool can[Memory.Allocate, Memory.Release, Abort.Panic, Unsafe.PointerCast]:
    region scratch:
        holder: mutable Holder& = get perhaps_at(address) else return false
        count: usize = noted(holder, 0)
        copy: darray[i64] = copied(holder)
        return false if count != 100 or not scribble() or not good(copy)
    true

def filled_at(address: uintptr) -> bool can[Memory.Allocate, Memory.Release, Abort.Panic, Unsafe.PointerCast]:
    filled(&holder_at(address).numbers)
    used(address) and scribble() and good(&holder_at(address).numbers)

def main() -> i32 can[Memory.Allocate, Memory.Release, Abort.Panic, Unsafe.PointerCast]:
    0 if filled_at(placed()) else 1
PROGRAM

# Numbers hold no storage, however they are written, so an owner with some may go anywhere.
runs numbers_beside_owner <<'PROGRAM'
extern calloc(count: usize, size: usize) -> uintptr

struct Budget:
    memory: owned region
    spent: mutable darray[i64] @memory
    asked: mutable i64
    mask: i64
    weight: f64
    ends: i64[2]
    last: i64?

def budget_at(address: uintptr) -> mutable Budget& can[Unsafe.PointerCast]:
    address.cast[mutable Budget&] can Unsafe.PointerCast

def begun(first: bool) -> Budget error[Bad] can[Memory.Allocate, Abort.Panic]:
    raise Bad.Worse if not first
    region memory(4096)
    Budget{memory: move memory, spent: counted(100), asked: -1 if first else 0, mask: ~1, weight: -1.5, ends: [-1, 2], last: -1}

def kept(budget: Budget) -> uintptr can[Abort.Panic, Unsafe.PointerCast]:
    address: uintptr = calloc(1, size_of(Budget))
    _ =
        place: mutable Budget& = budget_at(address)
        place[0] <- move budget
    address

def opened_budget() -> uintptr can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    catch begun(true):
        budget: kept(move budget)
        error _: 0

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    address: uintptr = opened_budget()
    return 1 if address == 0 or not scribble()
    budget: Budget& = budget_at(address)
    return 2 if budget.asked != -1 or budget.mask != -2 or budget.ends[0] != -1
    0 if good(&budget.spent) else 3
PROGRAM

# The value is built before the call gives the reference to its owner.
with_owner_outside <<'PROGRAM' | refused owner_without_name 'declare the owner or a reference to it first'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast, Unsafe.Alias, Global{Read,Write}]:
    address: uintptr = placed()
    can Global.Write:
        holder_at(address).numbers <- counted(100)
    0
PROGRAM

# After the second line the reference leads to an owner with another region.
with_owner_outside <<'PROGRAM' | refused owner_exchanged 'whose region is not known here'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast, Unsafe.Alias, Global{Read,Write}]:
    holder: mutable Holder& = holder_at(placed()) can Global{Read,Write}
    can Global.Write:
        holder <- holder_at(placed())
        holder.numbers.push(1)
    0
PROGRAM

# Nothing says which region a container at an address grows in.
with_owner_outside <<'PROGRAM' | refused address_pushed 'has no region to grow into'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    address: uintptr = calloc(1, size_of(Row))
    row: mutable Row& = address.cast[mutable Row&] can Unsafe.PointerCast
    row.items.push(1)
    0
PROGRAM

# Nor may it grow in the region of the body, which ends before the container does.
with_owner_outside <<'PROGRAM' | refused address_pushed_in_body 'whose region is not known here'
def grow_at(address: uintptr) -> usize can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    row: mutable Row& = address.cast[mutable Row&] can Unsafe.PointerCast
    row.items.push(1)
    counted(3).count

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    0 if grow_at(calloc(1, size_of(Row))) == 3 else 1
PROGRAM

with_owner_outside <<'PROGRAM' | refused address_passed 'cannot infer the region of parameter "numbers"'
def row_at(address: uintptr) -> mutable Row& can[Unsafe.PointerCast]:
    address.cast[mutable Row&] can Unsafe.PointerCast

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    filled(&row_at(calloc(1, size_of(Row))).items)
    0
PROGRAM

# A function that stores in a part of an owner is handed the owner's region.
with_owner_outside <<'PROGRAM' | runs part_renewed
def renewed(row: mutable Row&, count: i64) -> void can[Memory.Allocate, Abort.Panic]:
    row.items <- counted(count)

def renewed_at(address: uintptr) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    renewed(&holder_at(address).row, 100)

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    address: uintptr = placed()
    renewed_at(address)
    return 1 if not scribble()
    holder: Holder& = holder_at(address)
    0 if good(&holder.row.items) else 2
PROGRAM

# Storage at an address that no owner holds. What a function allocates may stay there only in the
# region of a parameter, and not in one that the function opens; what allocates nothing may always.
cat >> "$work/outside" <<'PROGRAM'
def row_at(address: uintptr) -> mutable Row& can[Unsafe.PointerCast]:
    address.cast[mutable Row&] can Unsafe.PointerCast

def put_items(row: mutable Row&, items: darray[i64]) -> void:
    row.items <- items

def made_row(count: i64) -> Row can[Memory.Allocate, Abort.Panic]:
    Row{items: counted(count)}

PROGRAM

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
with_owner_outside <<'PROGRAM' | refused lost_at_address 'is stored where only a call leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    row_at(calloc(1, size_of(Row)))[0] <- made_row(100)
    0
PROGRAM

with_owner_outside <<'PROGRAM' | refused lost_through_call 'is stored where only a call leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    row: mutable Row& = row_at(calloc(1, size_of(Row)))
    put_items(row, counted(100))
    0
PROGRAM

with_owner_outside <<'PROGRAM' | refused lost_in_opened_region 'is stored where only a call leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    region memory(4096)
    row_at(calloc(1, size_of(Row)))[0] <- made_row(100)
    destroy memory
    0
PROGRAM

# `kept_row` allocates nothing, but keeps what its caller allocates.
with_owner_outside <<'PROGRAM' | refused lost_with_parameter 'is stored where only a call leads'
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

with_shared_name <<'PROGRAM' | refused plain_beside_generic 'is stored where only a call leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    0 if Rows::settled(made_row(100)) != 0 else 1
PROGRAM

with_shared_name <<'PROGRAM' | refused top_level_beside_generic 'is stored where only a call leads'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    0 if settled(made_row(100)) != 0 else 1
PROGRAM

echo "$SMOKE OK"
