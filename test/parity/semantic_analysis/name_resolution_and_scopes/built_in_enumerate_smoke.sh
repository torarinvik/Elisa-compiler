#!/usr/bin/env bash
# `values.enumerate()` of an array or a string is the built-in one. A function `enumerate` that the
# call cannot see, or that takes something else, changes nothing; one that it can see and that takes
# the value as well makes the call ambiguous. On a type of the program the program's function runs.
#
# Usage: test/parity/semantic_analysis/name_resolution_and_scopes/built_in_enumerate_smoke.sh
#        (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/built-in-enumerate.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "built-in enumerate smoke FAIL: $1" >&2; exit 1; }

# Builds standard input at -O0 and -O2 and expects exit status 0.
runs() {
  local name="$1" level status
  cat > "$work/$name.elisa"
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/$name" "$work/$name.elisa" > "$work/log" 2>&1 ||
      { grep -v warning "$work/log" >&2; fail "$name does not build at $level"; }
    status=0; "$work/$name" || status=$?
    [ "$status" -eq 0 ] || fail "$name exits with $status at $level"
  done
}

# Expects standard input to be refused with a message that holds TEXT.
refused() {
  local name="$1" text="$2"
  cat > "$work/$name.elisa"
  ! "$ELISAC" -emit exe -o "$work/$name" "$work/$name.elisa" > "$work/log" 2>&1 || fail "$name was accepted"
  grep -qF -- "$text" "$work/log" || { grep -v warning "$work/log" >&2; fail "$name is refused for another reason"; }
}

HIDDEN='module Elsewhere:
    private:
        def enumerate(values: darray[i64]) -> darray[i64] can[Memory.Allocate]:
            [value + 100 for value in values]
    public:
        def used(values: darray[i64]) -> i64 can[Memory.Allocate, Abort.Panic]:
            enumerate(values)[0]
'
OWN='def enumerate(values: darray[i64]) -> darray[(place: i64, value: i64)] can[Memory.Allocate]:
    [(place: value + 100, value: value) for value in values]
'
LOOP='def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        values: darray[i64] = [1, 2]
        text: sview = "ab"
        places: i64 = (sum + place.i64() for place, value in values.enumerate() with sum: i64 = 0)
        return 1 if places != 1
        for place, byte in text.enumerate():
            return 2 if byte != 97 + place.u8()
        for place, value in values.enumerate():
            return 3 if value != place.i64() + 1
        0
'
runs hidden <<< "$HIDDEN
$LOOP"

runs program_type <<'PROGRAM'
struct Table:
    rows: i64

def enumerate(table: Table) -> darray[i64] can[Memory.Allocate]:
    [table.rows, 5]

def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        table: Table = Table{rows: 4}
        values: darray[i64] = [1, 2]
        own: i64 = (sum + row for row in table.enumerate() with sum: i64 = 0)
        places: i64 = (sum + place.i64() for place, value in values.enumerate() with sum: i64 = 0)
        0 if own == 9 and places == 1 else 1
PROGRAM

# A function of that name that takes no array does not make a borrowed one dangle.
runs unrelated <<'PROGRAM'
struct Batch:
    name: view[u8]
    sizes: darray[i64]

struct Step:
    batches: darray[Batch]

struct Frame:
    sums: darray[i64]

module Handles:
    public:
        def at[T](handle: uintptr) -> mutable T& can[Unsafe.PointerCast]:
            handle.cast[mutable T&] can Unsafe.PointerCast

struct Space:
    size: i64

module Rows:
    public:
        def at(frame: Frame&, row: usize) -> i64 can[Abort.Panic]:
            frame.sums[row]

module Elsewhere:
    private:
        def enumerated(space: Space&, second: i64) -> i64:
            space.size + second
    public:
        def enumerate(handle: uintptr, second: i64, third: i64) -> i64 can[Unsafe.PointerCast]:
            enumerated(Handles::at[Space](handle), second) + third

def planned(stream: mutable void&, batches: darray[Batch]&) -> Frame can[Abort.Panic, Memory.Allocate]:
    sums, count =
        for place, batch in batches.enumerate() |stream, sums: mutable darray[i64] = [], count: i64 = 0| -> (sums, count):
            sums.push(place.i64() * batch.sizes[0])
    Frame{sums: sums}

def planned_all(stream: mutable void&, steps: darray[Step]&) -> i64 can[Abort.Panic, Memory.Allocate]:
    for step in steps |stream, total: i64 = 0| -> total:
        frame: Frame = planned(stream, &step.batches)
        total <- total + frame.sums[1]

def main() -> i64:
    can Memory.Allocate, Abort.Panic, Unsafe.PointerCast:
        number: mutable i64 = 0
        name: darray[u8] = [97]
        steps: darray[Step] = [Step{batches: [Batch{name: name[:], sizes: [5]}, Batch{name: name[:], sizes: [6]}]}]
        0 if planned_all((&number).cast[mutable void&], &steps) == 6 else 1
PROGRAM

AMBIGUOUS='it is built in, and "enumerate" of this program takes the value too'
refused two_names "$AMBIGUOUS" <<< "$OWN
$LOOP"
refused one_name "$AMBIGUOUS" <<PROGRAM
$OWN
def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        values: darray[i64] = [1, 2]
        for item in values.enumerate():
            return item.place
        0
PROGRAM
refused of_a_module 'and "numbers::enumerate" of this program' <<PROGRAM
module numbers:
    public:
        def enumerate(values: view[i64]) -> darray[i64] can[Memory.Allocate]:
            [value + 100 for value in values]

using numbers

$LOOP
PROGRAM
refused hidden_one_name 'both need a name: `for place, item in values.enumerate()`' <<PROGRAM
$HIDDEN
def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        values: darray[i64] = [1, 2]
        for item in values.enumerate():
            return item
        0
PROGRAM
echo "built-in enumerate smoke PASS"
