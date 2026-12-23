#!/usr/bin/env bash
# A struct that owns a region moves, and what it keeps there grows before and after the move. The
# region then has another address, so nothing that grows may remember the old one: lists, dicts, sets,
# a dict within a struct or a list, and one that another function made or that is assigned later.
#
# Usage: test/parity/regions_and_memory/owned_regions/moved_owner_growth_smoke.sh
#        (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/moved-owner-growth.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "moved owner growth smoke FAIL: $1" >&2; exit 1; }

# The program for a kept value of the type KIND: how it starts, how KEY is added to PLACES, and
# whether it holds KEY.
program() {
  local kind="$1" start="$2" add="$3" holds="$4"
  cat <<PROGRAM
include "std:elisacore_runtime_prelude.elisa"
include "std:collections.elisa"

struct Index:
    cells: mutable dict[i64, i64]
    label: i64

struct Kept:
    memory: owned region
    places: mutable $kind @memory

def put(cells: mutable dict[i64, i64]&, key: i64) -> void can[Memory.Allocate, Abort.Panic]:
    cells.put(key, key * 3)

def worth(cells: dict[i64, i64]&, key: i64) -> i64:
    if cells.get(key) is value:
        value
    else:
        -1

def filled(count: i64) -> $kind can[Memory.Allocate, Abort.Panic]:
    places: mutable $kind = $start
    for key in 0..<count |places|:
        ${add//PLACES/places}
    places

def opened(count: i64) -> Kept can[Memory.Allocate, Abort.Panic]:
    region memory(4096)
    Kept{memory: move memory, places: filled(count)}

def grown(held: mutable Kept&, first: i64, end: i64) -> void can[Memory.Allocate, Abort.Panic]:
    for key in first..<end |held|:
        ${add//PLACES/held.places}

# Gives the owner to its caller after a growth.
def moved(count: i64) -> Kept can[Memory.Allocate, Abort.Panic]:
    held: mutable Kept = opened(count)
    grown(&held, count, 60)
    move held

# Takes the owner, lets it grow and gives it back.
def threaded(held: mutable Kept, first: i64, end: i64) -> Kept can[Memory.Allocate, Abort.Panic]:
    for key in first..<end |held|:
        ${add//PLACES/held.places}
    move held

# Regions of others, which take the storage that is free.
def noise() -> i64 can[Memory.Allocate, Abort.Panic]:
    cells: mutable dict[i64, i64] = {}
    for key in 0..<900 |cells|:
        cells.put(key, -1)
    cells.count.i64()

def is_right(held: Kept&, end: i64) -> bool can[Abort.Panic]:
    for key in 0..<end |good: bool = true| -> good:
        good <- false if not (${holds//PLACES/held.places})

def is_kept(count: i64) -> bool can[Memory.Allocate, Abort.Panic]:
    held: mutable Kept = moved(count)
    grown(&held, 60, 500)
    return false if noise() != 900 or not is_right(&held, 500)
    held <- threaded(move held, 500, 1200)
    return false if noise() != 900 or not is_right(&held, 1200)
    held.places <- filled(5)
    grown(&held, 5, 700)
    noise() == 900 and is_right(&held, 700)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    return 1 if not is_kept(0)
    0 if is_kept(5) else 2
PROGRAM
}

# Builds the program NAME from the rest of the arguments and expects exit status 0.
runs() {
  local name="$1" level status
  shift
  program "$@" > "$work/$name.elisa"
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/$name" "$work/$name.elisa" > "$work/log" 2>&1 ||
      { grep -v warning "$work/log" >&2; fail "$name does not build at $level"; }
    status=0; "$work/$name" || status=$?
    [ "$status" -eq 0 ] || fail "$name exits with $status at $level"
  done
}

runs list 'darray[i64]' '[]' 'PLACES.push(key * 3)' 'PLACES[key.usize()] == key * 3'
runs dict 'dict[i64, i64]' '{}' 'PLACES.put(key, key * 3)' 'worth(&PLACES, key) == key * 3'
runs set 'set[i64]' '{}' 'PLACES.add(key)' 'PLACES.contains(key)'
runs dict_of_lists 'dict[i64, darray[i64]]' '{}' 'PLACES.put(key, [key, key + 1])' 'PLACES.contains(key)'
runs struct_with_dict 'Index' 'Index{cells: {}, label: 4}' 'PLACES.cells.put(key, key * 3)' 'worth(&PLACES.cells, key) == key * 3'
runs list_of_dicts 'darray[dict[i64, i64]]' '[]' 'PLACES.push({})
        put(&PLACES[key.usize()], key)' 'worth(&PLACES[key.usize()], key) == key * 3'
echo "moved owner growth smoke PASS"
