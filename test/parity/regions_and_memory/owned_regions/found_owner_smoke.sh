#!/usr/bin/env bash
# What `get` finds has a single owner: its region is given back once and `__drop__` runs once, in
# every form of the programs in test/fixtures/owners_found_by_get. The regions are counted by
# region_ledger.c there, which also overwrites each one when it is given back.
#
# Usage: test/parity/regions_and_memory/owned_regions/found_owner_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
FIXTURES="$ROOT/test/fixtures/owners_found_by_get"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-found-owner.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

for program in regions drop_hooks; do
  "$STAGE1" -O0 -emit llvm -o "$WORK/$program.ll" "$FIXTURES/$program.elisa" >"$WORK/log" 2>&1 \
    || { fail "$program: not built: $(grep -v 'warning:' "$WORK/log" | head -1)"; continue; }
  sed 's/@arena_free(/@counted_arena_free(/g' "$WORK/$program.ll" >"$WORK/counted.ll"
  for optimization in 0 2; do
    name="$program -O$optimization"
    # shellcheck disable=SC2086 # the link flags are a list
    "$CLANG" -w "-O$optimization" $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/counted.ll" "$FIXTURES/region_ledger.c" "$RUNTIME" -lm -lpthread >"$WORK/log" 2>&1 \
      || { fail "$name: not linked: $(head -1 "$WORK/log")"; continue; }
    "$WORK/program" >/dev/null 2>"$WORK/ledger" || fail "$name: exit $?, want 0"
    [[ "$program" != regions ]] || grep -q '^regions: [1-9][0-9]* made, 0 kept, 0 given back more than once$' "$WORK/ledger" \
      || fail "$name: $(tail -1 "$WORK/ledger")"
  done
done
[[ "$failures" -eq 0 ]] || { echo "found owner smoke: $failures failure(s)" >&2; exit 1; }
echo "found owner smoke OK: what get finds is given back once"
