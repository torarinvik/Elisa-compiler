#!/usr/bin/env bash
# A struct, an enum or a view that holds a reference to an array of the caller: where the compiler
# cannot tell where the array is, it refuses to let it grow through the reference.
#
# Usage: test/parity/regions_and_memory/owned_regions/held_reference_refusals_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/held-reference-refusals.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "held reference refusals smoke FAIL: $1" >&2; exit 1; }

cat > "$work/shared.elisa" <<'PROGRAM'
struct Holder:
    items: mutable darray[usize]&

def grow(values: mutable darray[usize]&) -> void can[Memory.Allocate]:
    for turn in 0..<20 |values|:
        values.push(turn)

def grow_held(holder: mutable Holder&) -> void can[Memory.Allocate]:
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def each(count: usize, action: fn(usize) -> void can[Memory.Allocate]) -> void can[Memory.Allocate]:
    for turn in 0..<count:
        action(turn)
PROGRAM

cat > "$work/main.elisa" <<'PROGRAM'

def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        values: mutable darray[usize] = []
        form(&values)
        values.count.i64() - 20
PROGRAM

# refuses NAME: the function `form` on standard input has no place that is known for what grows.
refuses() {
  cat "$work/shared.elisa" - "$work/main.elisa" > "$work/$1.elisa"
  if "$ELISAC" -emit exe -o "$work/$1" "$work/$1.elisa" > "$work/log" 2>&1; then fail "$1 is accepted"; fi
  grep -Eq "whose region is not known here|cannot infer the region of parameter|has no region to grow into" "$work/log" ||
    { grep -v warning: "$work/log" >&2; fail "$1 is refused for another reason"; }
}
refuses passed_whole <<'PROGRAM'

def form(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: mutable Holder = Holder{items: edges}
    grow_held(&holder)
PROGRAM
refuses passed_by_value <<'PROGRAM'

def grow_value(holder: Holder) -> void can[Memory.Allocate]:
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def form(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    grow_value(Holder{items: edges})
PROGRAM
refuses passed_local_by_value <<'PROGRAM'

def grow_value(holder: Holder) -> void can[Memory.Allocate]:
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def form(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder = Holder{items: edges}
    grow_value(holder)
PROGRAM
refuses optional_held <<'PROGRAM'

def form(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder? = Holder{items: edges}
    if holder is found:
        for turn in 0..<20 |found|:
            found.items.push(turn)
PROGRAM
refuses comprehension <<'PROGRAM'

def form(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders: darray[Holder] = [Holder{items: edges} for _ in 0..<2]
    for turn in 0..<20 |holders|:
        holders[1].items.push(turn)
PROGRAM
refuses captured <<'PROGRAM'

def form(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder = Holder{items: edges}
    each(20, fn(turn) => holder.items.push(turn))
PROGRAM
refuses given_holders <<'PROGRAM'

def grow_first(holders: darray[Holder]) -> void can[Memory.Allocate]:
    for turn in 0..<20 |holders|:
        holders[0].items.push(turn)

def form(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders: darray[Holder] = [Holder{items: edges}]
    grow_first(holders)
PROGRAM
refuses view_of_holders <<'PROGRAM'

def grow_view(holders: view[Holder]) -> void can[Memory.Allocate]:
    for turn in 0..<20 |holders|:
        holders[0].items.push(turn)

def form(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holders: darray[Holder] = [Holder{items: edges}]
    grow_view(holders[:])
PROGRAM
refuses enum_payload <<'PROGRAM'

enum Slot:
    Held(items: mutable darray[usize]&)
    Free

def form(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    slot: Slot = Slot.Held(items: edges)
    match slot:
        Slot.Held(items):
            for turn in 0..<20 |items|:
                items.push(turn)
        Slot.Free: pass
PROGRAM
refuses enum_in_struct <<'PROGRAM'

enum Slot:
    Held(holder: Holder)
    Free

def form(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    slot: Slot = Slot.Held(Holder{items: edges})
    match slot:
        Slot.Held(held_one):
            for turn in 0..<20 |held_one|:
                held_one.items.push(turn)
        Slot.Free: pass
PROGRAM
refuses method <<'PROGRAM'

def add_all(holder: Holder) -> void can[Memory.Allocate]:
    for turn in 0..<20 |holder|:
        holder.items.push(turn)

def form(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder = Holder{items: edges}
    holder.add_all()
PROGRAM
refuses returned_growth <<'PROGRAM'

def give(holder: Holder) -> mutable darray[usize]&:
    holder.items

def form(edges: mutable darray[usize]&) -> void can[Memory.Allocate]:
    holder: Holder = Holder{items: edges}
    grow(give(holder))
PROGRAM
echo "held reference refusals smoke PASS"
