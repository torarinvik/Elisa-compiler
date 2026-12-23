#!/usr/bin/env bash
# Where a value is built does not depend on how the program is written: with or without a type on a
# local, taken apart from a tuple, given by a block, a loop or an arm, stored through a reference or
# through what a call gives. Each form below stores the same numbers, which have to outlive the
# function that stores them.
#
# Usage: test/parity/regions_and_memory/owned_regions/store_forms_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
SMOKE="store forms smoke"
source "$(dirname -- "${BASH_SOURCE[0]}")/placement_programs.sh"

cat > "$work/shelf" <<'PROGRAM'
struct Shelf:
    numbers: mutable darray[i64]
    row: mutable Row
    size: mutable i64

def empty() -> Shelf:
    Shelf{numbers: [], row: Row{items: []}, size: 0}

def itself(shelf: mutable Shelf&) -> mutable Shelf&:
    shelf

def pair() -> (values: darray[i64], size: i64) can[Memory.Allocate, Abort.Panic]:
    (counted(100), 100)

def tried(fails: bool) -> darray[i64] error[Bad] can[Memory.Allocate, Abort.Panic]:
    raise Bad.Worse if fails
    counted(100)

def kept(shelf: mutable Shelf&, values: darray[i64]) -> void:
    shelf.numbers <- values

def kept_part(shelf: mutable Shelf&, values: darray[i64]) -> void:
    shelf.numbers <- Row{items: values}.items

PROGRAM

# Adds the form NAME, a function body that stores in `PLACE`, for the owner of the group.
form() {
  local name="$1"
  checks=$((checks + 1))
  { printf 'def store_%s(list: mutable darray[i64]&, place: mutable %s&) -> void can[Memory.Allocate, Abort.Panic]:\n    list.push(1)\n' "$name" "$owner"
    sed 's/^/    /'
    cat <<PROGRAM

def through_$name(place: mutable $owner&) -> i64 can[Memory.Allocate, Abort.Panic]:
    list: mutable darray[i64] = []
    store_$name(&list, place)
    list.count.i64()

def keeps_$name() -> bool can[Memory.Allocate, Abort.Panic]:
    place: mutable $owner = $made
    return false if through_$name(&place) != 1 or not scribble()
    good(&place.$field)

PROGRAM
  } >> "$work/forms"
  printf '    return %s if not keeps_%s()\n' "$checks" "$name" >> "$work/main"
}

group() {
  owner="$1" made="$2" field="$3" checks=0
  cat "$work/shelf" > "$work/forms"
  printf 'def main() -> i32 can[Memory.Allocate, Abort.Panic]:\n' > "$work/main"
}

# The exit status is the number of the first form whose numbers are gone.
group_runs() {
  printf '    0\n' >> "$work/main"
  cat "$work/forms" "$work/main" | runs "$1"
}

# Locals of every kind, stored in an owner.
group Holder "opened()" numbers
form untyped <<'BODY'
values = counted(100)
place.numbers <- values
BODY
form untyped_struct <<'BODY'
row = Row{items: counted(100)}
place.numbers <- row.items
BODY
form taken_apart <<'BODY'
values, size = pair()
list.push(size) if size == 0
place.numbers <- values
BODY
form taken_apart_as_written <<'BODY'
size, values = 100, counted(100)
list.push(size) if size == 0
place.numbers <- values
BODY
form block <<'BODY'
values =
    made = counted(100)
    made
place.numbers <- values
BODY
form choice <<'BODY'
values = counted(100) if list.count == 1 else counted(3)
place.numbers <- values
BODY
form arm <<'BODY'
values = match list.count:
    1:
        made = counted(100)
        made
    _: counted(3)
place.numbers <- values
BODY
form caught <<'BODY'
values = catch tried(true):
    found: found
    error _: counted(100)
place.numbers <- values
BODY
group_runs owner_locals

# What a loop yields outlives the loop, also when its size is known.
group Holder "opened()" numbers
form loop <<'BODY'
values = for index in 0..<100 |made: darray[i64] = []| -> made:
    made.push(index)
place.numbers <- values
BODY
form typed_loop <<'BODY'
values: darray[i64] = for index in 0..<100 |made: darray[i64] = []| -> made:
    made.push(index)
place.numbers <- values
BODY
form two_yields <<'BODY'
values, sum = for index in 0..<100 |made: darray[i64] = [], sum: i64 = 0| -> made, sum:
    made.push(index)
    sum <- sum + index
list.push(sum) if sum == 0
place.numbers <- values
BODY
group_runs owner_loops

runs returned_loops <<'PROGRAM'
def looped() -> darray[i64] can[Memory.Allocate, Abort.Panic]:
    values: darray[i64] = for index in 0..<100 |made: darray[i64] = []| -> made:
        made.push(index)
    values

def looped_in_row() -> Row can[Memory.Allocate, Abort.Panic]:
    values: darray[i64] = for index in 0..<100 |made: darray[i64] = []| -> made:
        made.push(index)
    Row{items: values}

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    values: darray[i64] = looped()
    row: Row = looped_in_row()
    return 1 if not scribble()
    return 2 if not good(&values)
    0 if good(&row.items) else 3
PROGRAM

# Statements in the arms of a value, and in blocks.
arms() {
form match_arm <<'BODY'
done: i64 = match list.count:
    1:
        place.numbers <- counted(100)
        1
    _: 0
list.push(done) if done == 0
BODY
form catch_arm <<'BODY'
done: usize = catch tried(false):
    found:
        place.numbers <- counted(100)
        found.count
    error _: 0
list.push(1) if done == 0
BODY
form error_arm <<'BODY'
done: usize = catch tried(true):
    found: found.count
    error _:
        place.numbers <- counted(100)
        1
list.push(1) if done == 0
BODY
form loop_body <<'BODY'
done: i64 = for index in 0..<2 |place, done: i64 = 0| -> done:
    place.numbers <- counted(100)
    done <- done + index
list.push(done) if done == 0
BODY
form reference_in_block <<'BODY'
_ =
    row: mutable Row& = &place.row
    row[0] <- Row{items: counted(100)}
place.numbers <- place.row.items.clone()
BODY
}
group Holder "opened()" numbers
arms
group_runs owner_arms
group Shelf "empty()" numbers
arms
form several_places <<'BODY'
place.numbers, place.size <- (counted(100), 100)
BODY
form several_from_a_call <<'BODY'
place.numbers, place.size <- pair()
BODY
form through_a_call <<'BODY'
itself(place).numbers, place.size <- (counted(100), 100)
BODY
group_runs parameter_arms

# A part of a value that is put together where it is used.
group Shelf "empty()" numbers
form part_of_literal <<'BODY'
place.numbers <- Row{items: counted(100)}.items
BODY
form part_of_change <<'BODY'
place.numbers <- (place.row{items = counted(100)}).items
BODY
form part_of_choice <<'BODY'
place.numbers <- (Row{items: counted(100)} if list.count == 1 else place.row).items
BODY
form part_in_literal <<'BODY'
place.row <- Row{items: Row{items: counted(100)}.items}
place.numbers <- place.row.items
BODY
form part_handed_over <<'BODY'
kept(place, Row{items: counted(100)}.items)
BODY
form part_kept_by_a_call <<'BODY'
kept_part(place, counted(100))
BODY
group_runs parts_put_together

# References without a written type.
group Shelf "empty()" row.items
form untyped_reference <<'BODY'
row = &place.row
row[0] <- Row{items: counted(100)}
BODY
form untyped_choice <<'BODY'
other: mutable Row = Row{items: []}
row = &place.row if list.count == 1 else &other
row[0] <- Row{items: counted(100)}
BODY
form untyped_from_a_call <<'BODY'
shelf = itself(place)
shelf.row <- Row{items: counted(100)}
BODY
group_runs parameter_references

echo "$SMOKE OK"
