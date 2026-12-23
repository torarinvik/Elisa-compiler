#!/usr/bin/env bash
# `move holder.part` gives away a part that owns a region. What stays behind owns nothing, so the
# end of the holder does not free the region, wherever the part is and goes, and also where only one
# branch moves it. The same holds for what `get ... else` and a `match` return.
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

struct Perhaps:
    numbers: mutable Numbers?

struct Box[T]:
    value: mutable T

def handed(given: Numbers) -> Numbers:
    move given

def dropped(given: Numbers) -> void:
    pass

def of_a_parameter(held: Pair) -> Numbers:
    move held.first

def by_a_call() -> Numbers can[Memory.Allocate, Abort.Panic]:
    held: mutable Pair = pair()
    dropped(move held.second)
    handed(move held.first)

def through_another() -> Numbers can[Memory.Allocate, Abort.Panic]:
    held: mutable Pair = pair()
    other: mutable Pair = Pair{first: move held.first, second: numbers(300)}
    move other.first

def after_a_change() -> Numbers can[Memory.Allocate, Abort.Panic]:
    held: mutable Pair = pair()
    held.first <- numbers(400)
    taken: Numbers = move held.first
    held.first <- numbers(500)
    move taken

def of_a_box() -> Numbers can[Memory.Allocate, Abort.Panic]:
    box: mutable Box[Numbers] = Box[Numbers]{value: numbers(100)}
    move box.value

def of_a_tuple() -> Numbers can[Memory.Allocate, Abort.Panic]:
    held: mutable (numbers: Numbers, count: i64) = (numbers(100), 3)
    move held.numbers

def of_an_optional() -> Numbers can[Memory.Allocate, Abort.Panic]:
    perhaps: mutable Perhaps = Perhaps{numbers: numbers(100)}
    get move perhaps.numbers else return numbers(200)

def found(start: i64) -> Numbers? can[Memory.Allocate, Abort.Panic]:
    return null if start < 0
    numbers(start)

def of_a_found_one(start: i64) -> Numbers can[Memory.Allocate, Abort.Panic]:
    get found(start) else return numbers(200)

def of_a_match(start: i64) -> Numbers can[Memory.Allocate, Abort.Panic]:
    match start:
        0:
            made: Numbers = numbers(100)
            move made
        _: numbers(200)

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
    parameter: Numbers = of_a_parameter(pair())
    called: Numbers = by_a_call()
    through: Numbers = through_another()
    changed: Numbers = after_a_change()
    boxed: Numbers = of_a_box()
    paired: Numbers = of_a_tuple()
    optional: Numbers = of_an_optional()
    got: Numbers = of_a_found_one(100)
    missed: Numbers = of_a_found_one(-1)
    matched: Numbers = of_a_match(0)
    return 1 if noise() != 5000 or noise() != 5000
    return 2 if not holds(&local, 100)
    return 3 if not holds(&inner, 100)
    return 4 if not holds(&chosen, 100)
    return 5 if not holds(&other, 200)
    return 6 if not holds(&parameter, 100)
    return 7 if not holds(&called, 100)
    return 8 if not holds(&through, 100)
    return 9 if not holds(&changed, 400)
    return 10 if not holds(&boxed, 100)
    return 11 if not holds(&paired, 100)
    return 12 if not holds(&optional, 100)
    return 13 if not holds(&got, 100)
    return 14 if not holds(&missed, 200)
    return 15 if not holds(&matched, 100)
    0
PROGRAM
for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/program" "$work/program.elisa" > "$work/log" 2>&1 ||
    { grep -v warning "$work/log" >&2; fail "does not build at $level"; }
  status=0; "$work/program" || status=$?
  [ "$status" -eq 0 ] || fail "exits with $status at $level"
done
echo "moved part smoke PASS"
