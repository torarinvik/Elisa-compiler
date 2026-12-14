#!/usr/bin/env bash
# A comprehension with several `for` clauses takes its region from its destination like one
# with a single clause: bound to a typed local inside a value block, it compiles and runs.
# Passed straight as a call argument it still has no region and is refused.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/nested-comprehension.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "nested comprehension block region smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

cat >"$WORK/block.elisa" <<'ELISA'
include "std:collections.elisa"

struct Box:
    items: mutable darray[i64]

def filled(box: mutable Box, width: i64) -> Box can[Memory.Allocate, Abort.Panic]:
    box.items <-
        grid: darray[i64] = [row * width + column for row in 0..<width for column in 0..<width]
        grid
    box

def summed(width: i64) -> i64 can[Memory.Allocate, Abort.Panic]:
    total: darray[i64] =
        grid: darray[i64] = [row + column for row in 0..<width for column in 0..<width if column > row]
        grid
    (sum + item for item in total with sum: i64 = 0)

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    filled(Box{items: []}, 3).items.count.i64() + summed(3)
ELISA
"$STAGE1" -emit exe -o "$WORK/block" "$WORK/block.elisa" >"$WORK/block.log" 2>&1 || { cat "$WORK/block.log" >&2; fail "a nested comprehension bound in a value block did not compile"; }
set +e
"$WORK/block"
status=$?
set -e
# 9 cells, then (0+1) + (0+2) + (1+2) = 6.
[[ $status -eq 15 ]] || fail "the program exited $status, not 15"

cat >"$WORK/argument.elisa" <<'ELISA'
include "std:collections.elisa"

def count(values: darray[i64]) -> i64:
    values.count.i64()

def main() -> i64 can[Memory.Allocate, Abort.Panic]:
    count([row + column for row in 0..<2 for column in 0..<2])
ELISA
if "$STAGE1" -emit obj -o "$WORK/argument.o" "$WORK/argument.elisa" >"$WORK/argument.log" 2>&1; then
    fail "a nested comprehension passed as an argument compiled without a region"
fi
grep -Fq "has no region to allocate in" "$WORK/argument.log" || { cat "$WORK/argument.log" >&2; fail "the argument was refused for another reason"; }
echo "nested comprehension block region smoke OK"
