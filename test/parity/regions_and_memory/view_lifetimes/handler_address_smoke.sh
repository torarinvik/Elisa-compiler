#!/usr/bin/env bash
# The address of a local that goes through an operation of an effect. Where no handler of the
# operation keeps it, the local may be lent like that; where one does, it is refused.
#
# Usage: test/parity/regions_and_memory/view_lifetimes/handler_address_smoke.sh
#        (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/handler-address.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "handler address smoke FAIL: $1" >&2; exit 1; }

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

runs lent <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

effect Reader:
    def read(place: usize, numbers: mutable darray[f64]&) -> usize?

struct Texts:
    values: mutable darray[cstr]

extern strtod(text: cstr, rest: f64&) -> f64

handler static Reading(texts: mutable Texts&) for Reader:
    def read(place: usize, numbers: mutable darray[f64]&) -> usize?:
        numbers.push(0.0)
        numbers[0] <- strtod(texts.values[place], &numbers[0])
        numbers.count

def helped(place: usize, numbers: mutable darray[f64]&) -> usize? can[Reader, Memory.Allocate, Abort.Panic]:
    numbers.clear()
    found: usize = get Reader.read(place, numbers) else return null
    found

def summed(places: usize) -> f64 can[Reader, Memory.Allocate, Abort.Panic]:
    for place in 0..<places |total: f64 = 0.0, numbers: darray[f64] = []| -> total:
        _ = helped(place, &numbers)
        total <- total + (sum + number for number in numbers with sum: f64 = 0.0)

def total(texts: mutable Texts&) -> f64 can[Memory.Allocate, Abort.Panic]:
    can Reader with Reading(texts):
        return summed(texts.values.count)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    texts: mutable Texts = Texts{values: ["1.5", "2.5"]}
    0 if total(&texts) == 4.0 else 1
PROGRAM
# What the handler counts in is a local, and the loop's function gets the caller's storage too.
runs counted <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

struct Store:
    memory: owned region
    bytes: mutable darray[u8] @memory
struct Given:
    text: darray[u8]
effect Suppliers:
    def supply() -> Given
handler static Counting(made: mutable i64&) for Suppliers:
    def supply() -> Given:
        made <- made + 1
        Given{text: [1, 2]}
def fill(store: mutable Store&) -> void can[Suppliers, Memory.Allocate]:
    given: Given = Suppliers.supply()
    store.bytes.extend(given.text[:])
struct State:
    count: mutable i64
enum Step:
    Wanted(number: i64)
    Lost
def next(store: mutable Store&, state: mutable State&) -> Step:
    state.count <- state.count + 1
    Step.Lost if state.count > 1 else Step.Wanted(state.count)
def through(store: mutable Store&, state: mutable State&) -> i64 can[Suppliers, Memory.Allocate]:
    while true |store, state| -> 0:
        match next(store, state):
            Step.Wanted(number): _ = Suppliers.supply()
            Step.Lost: return state.count
def filled(store: mutable Store&) -> i64 can[Memory.Allocate]:
    made: mutable i64 = 0
    state: mutable State = State{count: 0}
    can Suppliers with Counting(&made):
        _ = through(store, &state)
    made
def main() -> i32 can[Memory.Allocate]:
    region memory(256)
    store: mutable Store = Store{memory: move memory, bytes: []}
    0 if filled(&store) == 1 and store.bytes.count == 0 else 1
PROGRAM
refused kept 'function-local storage' <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

effect Reader:
    def read(numbers: mutable darray[f64]&) -> void

struct Kept:
    numbers: mutable darray[f64]&

handler static Keeping(kept: mutable Kept&) for Reader:
    def read(numbers: mutable darray[f64]&) -> void:
        kept.numbers as & <- numbers

def helped(numbers: mutable darray[f64]&) -> void can[Reader]:
    Reader.read(numbers)

def lent(kept: mutable Kept&) -> void can[Memory.Allocate, Abort.Panic]:
    can Reader with Keeping(kept):
        numbers: mutable darray[f64] = [1.0]
        helped(&numbers)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    first: mutable darray[f64] = [2.0]
    kept: mutable Kept = Kept{numbers: &first}
    lent(&kept)
    kept.numbers.count.i64()
PROGRAM
echo "handler address smoke PASS"
