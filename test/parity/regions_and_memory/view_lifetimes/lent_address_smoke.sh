#!/usr/bin/env bash
# The address of a local lent to a function that also gets the caller's storage. Where the
# function does not keep the address, the local may be lent; a local that itself refers to
# another local is still refused where what it holds is stored.
#
# Usage: test/parity/regions_and_memory/view_lifetimes/lent_address_smoke.sh
#        (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/lent-address.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "lent address smoke FAIL: $1" >&2; exit 1; }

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

# A C function that returns a number keeps no address.
runs c_function <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

extern strtod(text: cstr, rest: f64&) -> f64

struct Texts:
    values: mutable darray[cstr]

def read(texts: mutable Texts&, numbers: mutable darray[f64]&) -> usize? can[Memory.Allocate, Abort.Panic]:
    numbers.push(0.0)
    numbers[0] <- strtod(texts.values[0], &numbers[0])
    numbers.count

def helped(texts: mutable Texts&, numbers: mutable darray[f64]&) -> usize? can[Memory.Allocate, Abort.Panic]:
    found: usize = get read(texts, numbers) else return null
    found

def first(texts: mutable Texts&) -> f64 can[Memory.Allocate, Abort.Panic]:
    numbers: mutable darray[f64] = []
    _ = helped(texts, &numbers)
    numbers[0]

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    texts: mutable Texts = Texts{values: ["1.5"]}
    0 if first(&texts) == 1.5 else 1
PROGRAM
# A local reference is lent as the address of what it names.
runs local_reference <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

struct Store:
    memory: owned region
    bytes: mutable darray[u8] @memory

def counted(made: mutable i64&, store: mutable Store&) -> i64 can[Memory.Allocate]:
    while made < 3 |store, made| -> 0:
        made <- made + 1
        store.bytes.push(1)

def filled(store: mutable Store&) -> i64 can[Memory.Allocate]:
    made: mutable i64 = 0
    held: mutable i64& = &made
    _ = counted(held, store)
    made

def main() -> i64 can[Memory.Allocate]:
    region memory(256)
    store: mutable Store = Store{memory: move memory, bytes: []}
    0 if filled(&store) == 3 and store.bytes.count == 3 else 1
PROGRAM
refused holds_another 'function-local storage' <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

struct Held:
    number: mutable i64&

struct Kept:
    held: mutable Held

def keep(held: mutable Held&, kept: mutable Kept&) -> void:
    kept.held <- held

def lent(kept: mutable Kept&) -> void:
    made: mutable i64 = 0
    held: mutable Held = Held{number: &made}
    named: mutable Held& = &held
    keep(named, kept)

def main() -> i64:
    first: mutable i64 = 1
    kept: mutable Kept = Kept{held: Held{number: &first}}
    lent(&kept)
    kept.held.number
PROGRAM
echo "lent address smoke PASS"
