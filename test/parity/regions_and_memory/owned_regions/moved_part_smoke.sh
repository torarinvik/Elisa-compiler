#!/usr/bin/env bash
# `move holder.part` gives away a part that owns a region. What stays behind owns nothing, so the
# end of the holder does not free the region, whether the part is reached through one struct or two,
# and also where only one branch moves it.
#
# Usage: test/parity/regions_and_memory/owned_regions/moved_part_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/moved-part.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "moved part smoke FAIL: $1" >&2; exit 1; }

cat > "$work/program.elisa" <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

struct Numbers:
    memory: owned region
    values: mutable darray[i64] @memory

struct Pair:
    first: mutable Numbers
    second: mutable Numbers

struct Outer:
    pair: mutable Pair

def opened() -> Numbers can[Memory.Allocate, Abort.Panic]:
    region memory(256)
    Numbers{memory: move memory, values: []}

def fill(given: mutable Numbers&, start: i64) -> void can[Memory.Allocate, Abort.Panic]:
    for place in 0..<50 |given|:
        given.values.push(start + place)

def numbers(start: i64) -> Numbers can[Memory.Allocate, Abort.Panic]:
    made: mutable Numbers = opened()
    fill(&made, start)
    move made

def pair() -> Pair can[Memory.Allocate, Abort.Panic]:
    Pair{first: numbers(100), second: numbers(200)}

def of_a_local() -> Numbers can[Memory.Allocate, Abort.Panic]:
    held: mutable Pair = pair()
    move held.first

def of_two() -> Numbers can[Memory.Allocate, Abort.Panic]:
    held: mutable Outer = Outer{pair: pair()}
    move held.pair.first

def of_a_branch(first: bool) -> Numbers can[Memory.Allocate, Abort.Panic]:
    held: mutable Pair = pair()
    if first:
        return move held.first
    move held.second

def noise() -> usize can[Memory.Allocate, Abort.Panic]:
    cells: mutable darray[i64] = []
    for _ in 0..<5000 |cells|:
        cells.push(-1)
    cells.count

def holds(given: Numbers&, start: i64) -> bool:
    given.values.count == 50 and given.values[0] == start and given.values[49] == start + 49

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    local: Numbers = of_a_local()
    inner: Numbers = of_two()
    chosen: Numbers = of_a_branch(true)
    other: Numbers = of_a_branch(false)
    return 1 if noise() != 5000 or noise() != 5000
    return 2 if not holds(&local, 100)
    return 3 if not holds(&inner, 100)
    return 4 if not holds(&chosen, 100)
    return 5 if not holds(&other, 200)
    0
PROGRAM
for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/program" "$work/program.elisa" > "$work/log" 2>&1 ||
    { grep -v warning "$work/log" >&2; fail "does not build at $level"; }
  status=0; "$work/program" || status=$?
  [ "$status" -eq 0 ] || fail "exits with $status at $level"
done
echo "moved part smoke PASS"
