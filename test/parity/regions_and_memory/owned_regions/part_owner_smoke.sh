#!/usr/bin/env bash
# A call that leaves a value in a part of a struct, where the part owns the region: `kept(&described.parts,
# text(..))`. The value belongs in the region of the part, which may leave the struct, and neither in the
# struct's own region nor in the one of the function that makes it.
#
# Usage: test/parity/regions_and_memory/owned_regions/part_owner_smoke.sh
#        (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/part-owner.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "part owner smoke FAIL: $1" >&2; exit 1; }

# The program where the struct has the fields OWN beside its part, made by OPENED.
program() {
  local own="$1" opened="$2" given="$3"
  cat <<PROGRAM
include "std:elisacore_runtime_prelude.elisa"

struct Text:
    letters: darray[u8]

struct State:
    texts: mutable darray[Text]

struct Parts:
    memory: owned region
    state: mutable State @memory

struct Described:
$own
    parts: mutable Parts
    count: mutable i64

struct Report:
    described: mutable Described

def text(count: mutable i64&) -> Text can[Memory.Allocate, Abort.Panic]:
    count <- count + 1
    letters: mutable darray[u8] = []
    for place in 0..<40 |letters|:
        letters.push(count.u8())
    Text{letters: letters}

def kept(parts: mutable Parts&, made: Text) -> bool can[Memory.Allocate, Abort.Panic]:
    parts.state.texts.push(made)
    parts.state.texts.count == 1

def added(described: mutable Described&) -> bool can[Memory.Allocate, Abort.Panic]:
    kept(&described.parts, text(&described.count))

# Through two structs, and with what \`added\` is known to keep.
def reported(report: mutable Report&) -> bool can[Memory.Allocate, Abort.Panic]:
    _ = added(&report.described)
    kept(&report.described.parts, text(&report.described.count))

def opened() -> Described can[Memory.Allocate, Abort.Panic]:
    region memory(256)
$opened
    Described{$given parts: Parts{memory: move memory, state: State{texts: []}}, count: 0}

# The part outlives the struct that it was filled in.
def filled() -> Parts can[Memory.Allocate, Abort.Panic]:
    report: mutable Report = Report{described: opened()}
    for _ in 0..<20 |report|:
        _ = reported(&report)
    move report.described.parts

def noise() -> usize can[Memory.Allocate, Abort.Panic]:
    cells: mutable darray[i64] = []
    for _ in 0..<5000 |cells|:
        cells.push(-1)
    cells.count

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    parts: Parts = filled()
    _ = noise()
    return 1 if noise() != 5000 or parts.state.texts.count != 40
    for place in 0..<40:
        return 2 if parts.state.texts[place].letters.count != 40 or parts.state.texts[place].letters[39] != (place + 1).u8()
    0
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

runs only_the_part_owns '    name: i64' '' 'name: 1,'
runs both_own '    memory: owned region
    names: mutable darray[i64] @memory' '    region other(256)' 'memory: move other, names: [],'
echo "part owner smoke PASS"
