#!/usr/bin/env bash
# References to structs that own their region, kept in a view, an array, a list, a struct, a tuple
# or an enum. A function that is given such a struct grows it in the struct's own region, wherever
# the reference comes from. What grows in place needs a name for the struct first, and the compiler
# says so.
#
# Usage: test/parity/regions_and_memory/owned_regions/owner_references_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/owner-references.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "owner references smoke FAIL: $1" >&2; exit 1; }

cat > "$work/shared.elisa" <<'PROGRAM'
struct Table:
    slots: mutable darray[i64]

struct Learner:
    memory: owned region
    list: mutable darray[i64] @memory
    table: mutable Table @memory

struct Holder:
    learner: mutable Learner&

struct Family:
    memory: owned region
    friends: mutable darray[mutable Learner&] @memory

enum Slot:
    Held(learner: mutable Learner&)
    Free

# Grows partly in the region of whoever declares it.
struct Mixed:
    memory: owned region
    list: mutable darray[i64] @memory
    outside: mutable darray[i64]

def opened() -> Learner can[Memory.Allocate]:
    region memory(4096)
    Learner{memory: move memory, list: [], table: Table{slots: []}}

def family() -> Family can[Memory.Allocate]:
    region memory(4096)
    Family{memory: move memory, friends: []}

def mixed() -> Mixed can[Memory.Allocate]:
    region memory(4096)
    Mixed{memory: move memory, list: [], outside: []}

def learned(learner: mutable Learner&, count: i64) -> void can[Memory.Allocate]:
    for number in 0..<count |learner|:
        learner.list.push(number)
        learner.table.slots.push(number)

def mixed_learned(one: mutable Mixed&, count: i64) -> void can[Memory.Allocate]:
    for number in 0..<count |one|:
        one.outside.push(number)

def numbers(count: i64) -> darray[i64] can[Memory.Allocate]:
    [number for number in 0..<count]

# Takes what was freed too early, and overwrites it.
def overwritten() -> i64 can[Memory.Allocate, Abort.Panic]:
    others: darray[i64] = [77 for _ in 0..<20000]
    others[19999]

def is_whole(list: darray[i64]&, count: i64) -> bool can[Abort.Panic]:
    list.count.i64() == count and list[0] == 0 and list[count - 1] == count - 1
PROGRAM

cat "$work/shared.elisa" - > "$work/accepted.elisa" <<'PROGRAM'

def through_view(learners: view[mutable Learner&]) -> void can[Memory.Allocate, Abort.Panic]:
    learned(learners[0], 300)

def through_array(learners: mutable Learner&[2]&) -> void can[Memory.Allocate, Abort.Panic]:
    learned(learners[1], 300)

def through_list(learners: darray[mutable Learner&]) -> void can[Memory.Allocate, Abort.Panic]:
    learned(learners[0], 300)

def through_loop(learners: view[mutable Learner&]) -> void can[Memory.Allocate, Abort.Panic]:
    for learner in learners:
        learned(learner, 300)

def through_name(learners: view[mutable Learner&]) -> void can[Memory.Allocate, Abort.Panic]:
    learner: mutable Learner& = learners[0]
    for number in 0.i64()..<300 |learner|:
        learner.list.push(number)
    learner.table.slots <- numbers(300)

def through_numbered(learners: view[mutable Learner&]) -> void can[Memory.Allocate, Abort.Panic]:
    for place, learner in learners.enumerate():
        learner.list <- numbers(300)
        learner.table.slots <- numbers(300)

def through_struct(holder: Holder) -> void can[Memory.Allocate, Abort.Panic]:
    learned(holder.learner, 300)

def through_tuple(pair: (learner: mutable Learner&, count: i64)) -> void can[Memory.Allocate, Abort.Panic]:
    learned(pair.learner, pair.count)

def through_enum(slot: Slot) -> void can[Memory.Allocate, Abort.Panic]:
    match slot:
        Slot.Held(learner): learned(learner, 300)
        Slot.Free: pass

def through_owner(all: mutable Family&) -> void can[Memory.Allocate, Abort.Panic]:
    learned(all.friends[0], 300)

def through_local(first: mutable Learner&, second: mutable Learner&) -> void can[Memory.Allocate, Abort.Panic]:
    learners: mutable Learner&[2] = [first, second]
    learned(learners[1], 300)

# The count of forms that lost what they added.
def lost(way: i64) -> i64 can[Memory.Allocate, Abort.Panic]:
    first: mutable Learner = opened()
    second: mutable Learner = opened()
    learners: mutable Learner&[2] = [&first, &second]
    others: mutable Learner&[2] = [&second, &first]
    match way:
        0: through_view(learners[:])
        1: through_array(&others)
        2:
            list: darray[mutable Learner&] = [&first, &second]
            through_list(list)
        3: through_loop(learners[:])
        4: through_name(learners[:])
        5: through_struct(Holder{learner: &first})
        6: through_tuple((&first, 300))
        7: through_enum(Slot.Held(learner: &first))
        8:
            all: mutable Family = family()
            all.friends.push(&first)
            through_owner(&all)
            destroy all
        9: through_numbered(learners[:])
        _: through_local(&second, &first)
    return 1 if overwritten() != 77
    0 if is_whole(&first.list, 300) and is_whole(&first.table.slots, 300) else 1

def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        for way in 0.i64()..<11 |wrong: i64 = 0| -> wrong:
            wrong <- way + 1 if lost(way) != 0
PROGRAM
for level in -O0 -O2; do
  "$ELISAC" $level -emit exe -o "$work/accepted" "$work/accepted.elisa" > "$work/log" 2>&1 ||
    { grep -v warning: "$work/log" >&2; fail "a whole owner is refused at $level"; }
  result=0; MALLOC_PERTURB_=165 MallocScribble=1 "$work/accepted" || result=$?
  [ "$result" = 0 ] || fail "form $result lost what it added at $level"
done

# refuses NAME: a function on standard input grows something that has no region known there.
refuses() {
  cat "$work/shared.elisa" - > "$work/$1.elisa"
  if "$ELISAC" -emit exe -o "$work/$1" "$work/$1.elisa" > "$work/log" 2>&1; then fail "$1 is accepted"; fi
  grep -Eq 'name that struct before what it holds grows: `owner: mutable Owner& = owners\[0\]`|declare the owner or a reference to it first' "$work/log" ||
    { grep -v warning: "$work/log" >&2; fail "$1 is refused without the way to write it"; }
}
refuses pushed <<'PROGRAM'

def form(learners: view[mutable Learner&]) -> void can[Memory.Allocate, Abort.Panic]:
    learners[0].list.push(1)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    first: mutable Learner = opened()
    learners: mutable Learner&[1] = [&first]
    form(learners[:])
    0
PROGRAM
refuses stored <<'PROGRAM'

def form(learners: view[mutable Learner&]) -> void can[Memory.Allocate, Abort.Panic]:
    learners[0].list <- numbers(300)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    first: mutable Learner = opened()
    learners: mutable Learner&[1] = [&first]
    form(learners[:])
    0
PROGRAM
refuses pushed_through_owner <<'PROGRAM'

def form(all: mutable Family&) -> void can[Memory.Allocate, Abort.Panic]:
    all.friends[0].list.push(1)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    first: mutable Learner = opened()
    all: mutable Family = family()
    all.friends.push(&first)
    form(&all)
    0
PROGRAM
refuses pushed_through_struct <<'PROGRAM'

def form(holder: Holder) -> void can[Memory.Allocate, Abort.Panic]:
    holder.learner.list.push(1)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    first: mutable Learner = opened()
    form(Holder{learner: &first})
    0
PROGRAM
refuses grows_partly_outside <<'PROGRAM'

def form(all: view[mutable Mixed&]) -> void can[Memory.Allocate, Abort.Panic]:
    mixed_learned(all[0], 300)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    one: mutable Mixed = mixed()
    all: mutable Mixed&[1] = [&one]
    form(all[:])
    0
PROGRAM
echo "owner references smoke PASS"
