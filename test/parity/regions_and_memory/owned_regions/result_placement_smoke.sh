#!/usr/bin/env bash
# Where a function builds what it returns and what it stores: the result in the region its
# caller gives, a stored value in the region of the owner that keeps it.
#
# Freed memory often keeps its bytes, so every program runs with the allocator told to
# overwrite what is freed (MallocScribble on macOS, MALLOC_PERTURB_ with glibc).
#
# Usage: test/parity/regions_and_memory/owned_regions/result_placement_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/result-placement.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "result placement smoke FAIL: $1" >&2; exit 1; }

# The owner and the checks that every program below uses.
cat > "$work/prelude" <<'PROGRAM'
include "std:collections.elisa"

error Bad:
    Worse

struct Row:
    items: mutable darray[i64]

struct Holder:
    memory: owned region
    numbers: mutable darray[i64] @memory
    row: mutable Row @memory
    rows: mutable darray[Row] @memory
    table: mutable dict[i64, Row] @memory

def opened() -> Holder:
    region memory(4096)
    Holder{memory: move memory, numbers: [], row: Row{items: []}, rows: [], table: {}}

# Allocates enough to reuse what was freed.
def scribble() -> bool can[Memory.Allocate, Abort.Panic]:
    scratch: darray[i64] = [-7 for _ in 0..<30000]
    all value in scratch where value == -7

def counted(count: i64) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    [index for index in 0..<count]

def good(values: darray[i64]&) -> bool can[Abort.Panic]:
    values.count == 100 and (all index in 0..<100 where values[index] == index.i64())

PROGRAM

# Builds the prelude and standard input at -O0 and -O2 and expects exit status 0.
runs() {
  local name="$1" level status
  cat "$work/prelude" - > "$work/$name.elisa"
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/$name" "$work/$name.elisa" > "$work/log" 2>&1 || fail "$name $level: rejected: $(grep -v warning "$work/log" | head -1)"
    status=0; MallocScribble=1 MallocPreScribble=1 MALLOC_PERTURB_=165 "$work/$name" || status=$?
    [ "$status" -eq 0 ] || fail "$name $level: exited $status, expected 0"
  done
}

# Expects the prelude and standard input to be refused with a message that contains the given text.
refused() {
  local name="$1" expected="$2"
  cat "$work/prelude" - > "$work/$name.elisa"
  if "$ELISAC" -emit obj -o "$work/$name.o" "$work/$name.elisa" > "$work/log" 2>&1; then fail "$name: accepted"; fi
  grep -qF "$expected" "$work/log" || fail "$name: wrong message: $(grep -v warning "$work/log" | head -1)"
}

# The result of a function that also grows or reads an owner outlives the owner: plain,
# fallible, generic, recursive, optional, in a struct and in a tuple.
runs result_outlives_owner <<'PROGRAM'
def plain(values: mutable darray[i64]&) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    values.push(1)
    counted(100)

def fallible(values: mutable darray[i64]&, count: i64) -> darray[i64] error[Bad] can[Memory.Allocate, Abort.Panic]:
    raise Bad.Worse if count < 0
    values.push(count)
    [index for index in 0..<count]

def generic[X](values: mutable darray[X]&, item: X) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    values.push(item)
    counted(100)

def recursive(values: mutable darray[i64]&, depth: i64) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    return counted(100) if depth == 0
    values.push(depth)
    recursive(values, depth - 1)

def optional(values: mutable darray[i64]&) -> darray[i64]? can[Memory.Allocate, Abort.Panic]:
    values.push(1)
    counted(100)

def structured(values: mutable darray[i64]&) -> Row can[Memory.Allocate, Abort.Panic]:
    values.push(1)
    Row{items: counted(100)}

def paired(values: mutable darray[i64]&) -> (values: darray[i64], total: i64) can[Memory.Allocate, Abort.Panic]:
    values.push(1)
    items: darray[i64] = counted(100)
    (items, 4)

def through(way: i64) -> darray[i64] error[Bad] can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = opened()
    if way == 0:
        return plain(&holder.numbers)
    if way == 1:
        return try fallible(&holder.numbers, 100)
    if way == 2:
        return generic(&holder.numbers, 4)
    if way == 3:
        return recursive(&holder.numbers, 5)
    if way == 4:
        row: Row = structured(&holder.numbers)
        return row.items
    if way == 5:
        pair: (values: darray[i64], total: i64) = paired(&holder.numbers)
        return pair.values
    if optional(&holder.numbers) is found:
        return found
    []

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    for way in 0..<7:
        kept: darray[i64] = try through(way) else []
        return 20 if not scribble()
        return (way + 1).i32() if not good(&kept)
    0
PROGRAM

# A stored value lives in the owner's region: an owner that the function opens and returns,
# two owners, one reached through `is live`, and the entries of a dictionary.
runs stored_with_owner <<'PROGRAM'
def filled() -> Holder can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = opened()
    holder.numbers <- counted(100)
    row: Row = Row{items: counted(100)}
    holder.rows.push(row)
    holder.table.put(3, Row{items: counted(100)})
    move holder

def add_entry(holder: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    holder.table.put(3, Row{items: counted(100)})

def both(first: mutable Holder&, second: mutable Holder&) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    first.row <- Row{items: counted(100)}
    second.numbers <- counted(100)
    add_entry(second)
    counted(100)

def perhaps(owner: mutable Holder&?) -> i64 can[Memory.Allocate, Abort.Panic]:
    items: darray[i64] = counted(100)
    if owner is live:
        live.numbers <- items
        live.rows.push(Row{items: counted(100)})
        return 1
    0

def entry(holder: Holder&) -> bool can[Abort.Panic]:
    if holder.table.get(3) is found:
        return good(&found.items)
    false

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = filled()
    return 1 if not scribble()
    return 2 if not good(&holder.numbers) or not good(&holder.rows[0].items) or not entry(&holder)
    first: mutable Holder = opened()
    second: mutable Holder = opened()
    kept: darray[i64] = both(&first, &second)
    return 3 if not scribble()
    return 4 if not good(&first.row.items) or not good(&second.numbers) or not entry(&second)
    destroy first
    return 5 if not scribble() or not good(&second.numbers)
    return 6 if perhaps(&second) != 1 or not scribble()
    return 7 if not good(&second.numbers) or not good(&second.rows[0].items)
    return 10 if perhaps(null) != 0
    destroy second
    return 8 if not scribble()
    0 if good(&kept) else 9
PROGRAM

# The region follows a value through the calls that store it: a generic function, a method, an
# assignment to an element, an owner inside a struct, and functions that call each other.
runs stored_through_calls <<'PROGRAM'
struct Outer:
    label: i64
    inner: mutable Holder

struct Sets:
    memory: owned region
    names: mutable set[i64] @memory

def keep[X](rows: mutable darray[X]&, item: X) -> void can[Memory.Allocate, Abort.Panic]:
    rows.push(item)

def replace_first(rows: mutable darray[Row]&, item: Row) -> void can[Abort.Panic]:
    rows[0] <- item

def fill(holder: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    first: Row = Row{items: counted(3)}
    keep(&holder.rows, first)
    second: Row = Row{items: counted(100)}
    holder.rows.replace_first(second)

def inside(outer: mutable Outer&) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    outer.inner.numbers <- counted(100)
    outer.inner.rows.push(Row{items: counted(100)})
    counted(100)

def even(rows: mutable darray[Row]&, depth: i64) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    return counted(100) if depth == 0
    rows.push(Row{items: counted(100)})
    odd(rows, depth - 1)

def odd(rows: mutable darray[Row]&, depth: i64) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    return counted(100) if depth == 0
    rows.push(Row{items: counted(100)})
    even(rows, depth - 1)

def opened_sets() -> Sets:
    region memory(4096)
    Sets{memory: move memory, names: {}}

def add_names(sets: mutable Sets&) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    for index in 0..<200 |sets|:
        sets.names.add(index)
    counted(100)

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = opened()
    fill(&holder)
    return 1 if not scribble() or not good(&holder.rows[0].items)
    outer: mutable Outer = Outer{label: 1, inner: opened()}
    kept: darray[i64] = inside(&outer)
    return 2 if not scribble() or not good(&kept)
    return 3 if not good(&outer.inner.numbers) or not good(&outer.inner.rows[0].items)
    owner: mutable Holder = opened()
    last: darray[i64] = even(&owner.rows, 5)
    return 4 if not scribble() or owner.rows.count != 5 or not good(&owner.rows[4].items)
    destroy owner
    return 5 if not scribble() or not good(&last)
    sets: mutable Sets = opened_sets()
    more: darray[i64] = add_names(&sets)
    return 6 if not scribble() or not good(&more)
    0 if sets.names.count == 200 and (all index in 0..<200 where index.i64() in sets.names) else 7
PROGRAM

# A value that is stored and also returned is built once, in the owner's region, so the result
# must not be used after the owner is gone.
refused shared_with_owner 'an owner that ends before' <<'PROGRAM'
def shared(rows: mutable darray[Row]&) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    items: darray[i64] = counted(100)
    rows.push(Row{items: items})
    items

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = opened()
    kept: darray[i64] = shared(&holder.rows)
    destroy holder
    0 if good(&kept) else 1
PROGRAM

# An owner also ends with the block or the iteration it is declared in. What another owner
# keeps of its region may not be used after that, nor in the next iteration.
refused kept_past_block 'an owner that ends before' <<'PROGRAM'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = opened()
    if holder.rows.count == 0:
        inner: mutable Holder = opened()
        inner.numbers <- counted(100)
        holder.rows.push(Row{items: inner.numbers})
    0 if good(&holder.rows[0].items) else 1
PROGRAM

refused kept_past_iteration 'an owner that ends before' <<'PROGRAM'
def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = opened()
    for turn in 0..<2 |holder|:
        return 1 if turn > 0 and not good(&holder.rows[0].items)
        inner: mutable Holder = opened()
        inner.numbers <- counted(100)
        holder.rows.push(Row{items: inner.numbers})
    0
PROGRAM

# Another local, or a lambda, that shares an array with an owner may not be used after it either.
refused shared_with_given_owner 'an owner that ends before' <<'PROGRAM'
def give(holder: Holder) -> i64:
    holder.numbers.count.i64()

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = opened()
    items: darray[i64] = counted(100)
    holder.numbers <- items
    row: Row = Row{items: items}
    return 1 if give(move holder) != 100
    0 if good(&row.items) else 2
PROGRAM

refused shared_with_lambda 'an owner that ends before' <<'PROGRAM'
def built(build: fn(i64) -> darray[i64] can[Memory.Allocate, Abort.Panic]) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    build(1)

def shared(holder: mutable Holder&) -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    items: darray[i64] = counted(100)
    holder.numbers <- items
    built(fn(_turn) => items)

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = opened()
    kept: darray[i64] = shared(&holder)
    destroy holder
    0 if good(&kept) else 1
PROGRAM

# A literal that takes over a region keeps what was built in it, and what was built before it.
runs region_taken_over <<'PROGRAM'
def built_inside() -> Holder can[Memory.Allocate, Abort.Panic]:
    region memory(4096)
    numbers: darray[i64] = counted(100)
    Holder{memory: move memory, numbers: numbers, row: Row{items: counted(100)}, rows: [], table: {}}

def built_before() -> Holder can[Memory.Allocate, Abort.Panic]:
    numbers: darray[i64] = counted(100)
    region memory(4096)
    Holder{memory: move memory, numbers: numbers, row: Row{items: counted(100)}, rows: [], table: {}}

def reopened(owner: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    region memory(4096)
    numbers: darray[i64] = counted(100)
    owner <- Holder{memory: move memory, numbers: numbers, row: Row{items: counted(100)}, rows: [], table: {}}

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    inside: mutable Holder = built_inside()
    before: mutable Holder = built_before()
    again: mutable Holder = opened()
    reopened(&again)
    return 1 if not scribble()
    return 2 if not good(&inside.numbers) or not good(&inside.row.items)
    return 3 if not good(&before.numbers) or not good(&before.row.items)
    0 if good(&again.numbers) and good(&again.row.items) else 4
PROGRAM

# Built anywhere else, the arrays would outlive the holder's `destroy`, and memory would grow.
"$ELISAC" -O0 -emit llvm -o "$work/taken_over.ll" "$work/region_taken_over.elisa" > "$work/log" 2>&1 || fail "region_taken_over: no LLVM: $(grep -v warning "$work/log" | head -1)"
for function in built_inside reopened; do
  in_region="$(awk -v name="@$function(" '/^define / { inside = index($0, name) > 0 } inside && /call .*@counted\(.*ptr %memory\)/ { count++ } END { print count + 0 }' "$work/taken_over.ll")"
  [ "$in_region" -eq 2 ] || fail "region_taken_over: $function builds $in_region of its 2 arrays in the region that the holder takes over"
done

# What was built in a region ends with the owner that took the region over, stored there or
# not, and with the region itself when a call consumes it.
refused stored_in_taken_region 'an owner that ends before' <<'PROGRAM'
def give(holder: Holder) -> i64:
    holder.numbers.count.i64()

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    region memory(4096)
    numbers: darray[i64] = counted(100)
    holder: mutable Holder = Holder{memory: move memory, numbers: numbers, row: Row{items: []}, rows: [], table: {}}
    return 1 if give(move holder) < 0 or not scribble()
    0 if good(&numbers) else 2
PROGRAM

refused built_in_taken_region 'an owner that ends before' <<'PROGRAM'
def give(holder: Holder) -> i64:
    holder.numbers.count.i64()

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    region memory(4096)
    numbers: darray[i64] = counted(100)
    holder: mutable Holder = Holder{memory: move memory, numbers: [], row: Row{items: []}, rows: [], table: {}}
    return 1 if give(move holder) < 0 or not scribble()
    0 if good(&numbers) else 2
PROGRAM

refused built_in_consumed_region 'an owner that ends before' <<'PROGRAM'
def consumed(memory: owned region) -> i64:
    destroy memory
    4

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    region memory(4096)
    numbers: darray[i64] = counted(100)
    return 1 if consumed(move memory) != 4 or not scribble()
    0 if good(&numbers) else 2
PROGRAM

# A value cannot be built in the region of an owner that is opened after it.
refused owner_opened_late 'declare the owner or a reference to it first' <<'PROGRAM'
def made() -> Holder can[Memory.Allocate, Abort.Panic]:
    items: darray[i64] = counted(100)
    holder: mutable Holder = opened()
    holder.numbers <- items
    move holder

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    holder: mutable Holder = made()
    0 if good(&holder.numbers) else 1
PROGRAM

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

def parts_at(address: uintptr) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    numbers: mutable darray[i64]& = &holder_at(address).numbers
    filled(numbers)
    holder: mutable Holder& = holder_at(address)
    row: mutable Row& = &holder.row
    filled_row(row)

def parts_of(holder: mutable Holder&) -> void can[Memory.Allocate, Abort.Panic]:
    numbers: mutable darray[i64]& = &holder.numbers
    filled(numbers)
    filled_row(&itself(holder).row)

def through(address: uintptr) -> void can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    parts_of(holder_at(address))

def filled_well(address: uintptr) -> bool can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    return false if not scribble()
    holder: Holder& = holder_at(address)
    good(&holder.numbers) and good(&holder.row.items)

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    grown: uintptr = placed()
    grown_at(grown)
    return 1 if not filled_well(grown) or holder_at(grown).rows.count != 50
    stored: uintptr = placed()
    stored_at(stored)
    holder: Holder& = holder_at(stored)
    return 2 if not filled_well(stored) or not good(&holder.rows[0].items)
    in_parts: uintptr = placed()
    parts_at(in_parts)
    return 3 if not filled_well(in_parts)
    lent: uintptr = placed()
    through(lent)
    return 4 if not filled_well(lent)
    0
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

# The value is built before the call gives the reference to its owner.
with_owner_outside <<'PROGRAM' | refused owner_without_name 'declare the owner or a reference to it first'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    address: uintptr = placed()
    holder_at(address).numbers <- counted(100)
    0
PROGRAM

# After the second line the reference leads to an owner with another region.
with_owner_outside <<'PROGRAM' | refused owner_exchanged 'whose region is not known here'
def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    holder: mutable Holder& = holder_at(placed())
    holder <- holder_at(placed())
    holder.numbers.push(1)
    0
PROGRAM

# Nothing says which region a container at an address grows in.
with_owner_outside <<'PROGRAM' | refused address_pushed 'whose region is not known here'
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

with_owner_outside <<'PROGRAM' | refused address_passed 'cannot infer region parameter'
def row_at(address: uintptr) -> mutable Row& can[Unsafe.PointerCast]:
    address.cast[mutable Row&] can Unsafe.PointerCast

def main() -> i32 can[Memory.Allocate, Abort.Panic, Unsafe.PointerCast]:
    filled(&row_at(calloc(1, size_of(Row))).items)
    0
PROGRAM

echo "result placement smoke OK"
