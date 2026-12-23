#!/usr/bin/env bash
# What a function of a module returns depends on the owners it is handed only as far as its body
# says, as for a function outside of a module: a result that it builds may leave together with the
# owner or without it, and a view into the owner may not.
#
# Usage: test/parity/regions_and_memory/owned_regions/module_result_smoke.sh
#        (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/module-result.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "module result smoke FAIL: $1" >&2; exit 1; }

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

KEPT='include "std:elisacore_runtime_prelude.elisa"

struct Book:
    memory: owned region
    counts: mutable darray[i64] @memory

struct Worths:
    memory: owned region
    cells: mutable darray[i64] @memory

struct Both:
    book: mutable Book
    worths: mutable Worths

error Trouble:
    Empty

def opened() -> Book can[Memory.Allocate]:
    region memory(256)
    Book{memory: move memory, counts: [1, 2]}

module Values:
    public:
        def valued(book: Book&) -> Worths can[Memory.Allocate, Abort.Panic]:
            region memory(256)
            cells: mutable darray[i64] @memory = [count for count in book.counts]
            Worths{memory: move memory, cells: cells}

        def copied(counts: mutable darray[i64]&) -> darray[i64] error[Trouble] can[Memory.Allocate, Abort.Panic]:
            raise Trouble.Empty if counts.count == 0
            [count for count in counts]

        def seen(book: Book&) -> view[i64]:
            book.counts[:]'
runs with_the_owner <<PROGRAM
$KEPT

def both() -> Both can[Memory.Allocate, Abort.Panic]:
    book: Book = opened()
    worths: Worths = Values::valued(&book)
    Both{book: move book, worths: move worths}

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    made: Both = both()
    0 if made.worths.cells[1] == 2 and made.book.counts[0] == 1 else 1
PROGRAM
runs without_the_owner <<PROGRAM
$KEPT

def whole() -> darray[i64] error[Trouble] can[Memory.Allocate, Memory.Release, Abort.Panic]:
    book: mutable Book = opened()
    try Values::copied(&book.counts)

def main() -> i64 can[Memory.Allocate, Memory.Release, Abort.Panic]:
    found: darray[i64] = try whole() else return 1
    0 if found.count == 2 and found[1] == 2 else 2
PROGRAM
refused view_into_the_owner 'cannot return value' <<PROGRAM
$KEPT

def shown() -> view[i64] can[Memory.Allocate, Abort.Panic]:
    book: Book = opened()
    Values::seen(&book)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    shown()[0]
PROGRAM
echo "module result smoke PASS"
