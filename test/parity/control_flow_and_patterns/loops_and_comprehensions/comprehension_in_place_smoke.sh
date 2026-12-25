#!/usr/bin/env bash
# `known.extend([made(value) for value in values])` makes its elements at the end of `known`. A list of
# their own is made only where something in the comprehension might change `known`. What the programs
# answer is checked in test/fixtures/backend/lowered_bodies/lists_and_views/comprehensions_added.elisa.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT INT TERM HUP

# lists_made WANTED COMPREHENSION: how many lists beside `known` the function makes for it.
lists_made() {
    cat > "$WORK/added.elisa" <<EOF
def twice(value: i64) -> i64:
    value * 2

def noted(list: mutable darray[i64]&, value: i64) -> i64 can[Memory.Allocate, Abort.Panic]:
    list.push(value)
    value

def added(known: mutable darray[i64]&, values: view[i64], given: fn(i64) -> i64) -> void can[Memory.Allocate, Abort.Panic]:
    known.extend($2)
EOF
    "$STAGE1" -O0 -emit llvm -o "$WORK/added.ll" "$WORK/added.elisa" > "$WORK/said" 2>&1 || {
        echo "comprehension in place FAIL: not compiled: $2" >&2; cat "$WORK/said" >&2; exit 1; }
    local found
    found=$(grep -cE '%extend\.value\.tmp[0-9]* = alloca' "$WORK/added.ll" || true)
    [ "$found" = "$1" ] || { echo "comprehension in place FAIL: $found lists instead of $1: $2" >&2; exit 1; }
}

lists_made 0 '[value * 3 for value in values]'
lists_made 0 '[-1 for _ in 0..<values.len]'
lists_made 0 '[twice(value) for value in values]'
lists_made 0 '[twice(value) for value in values if value > 2]'
lists_made 0 '[value + known.count.i64() for value in values]'
lists_made 0 '[value + other for value in values for other in 0..<value]'
lists_made 1 '[noted(known, value) for value in values]'
lists_made 1 '[given(value) for value in values]'
echo 'comprehension in place smoke OK'
