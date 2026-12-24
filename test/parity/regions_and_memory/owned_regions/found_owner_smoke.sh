#!/usr/bin/env bash
# What `get` finds has a single owner: its region is given back once and `__drop__` runs once, in
# every form of the programs in test/fixtures/owners_found_by_get. The regions are counted by
# test/parity/region_ledger.sh, which also overwrites each one when it is given back.
#
# Usage: test/parity/regions_and_memory/owned_regions/found_owner_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/owners_found_by_get"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-found-owner.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

for program in regions one_after_another drop_hooks; do
  for optimization in 0 2; do
    name="$program -O$optimization"
    bash "$ROOT/test/parity/region_ledger.sh" "$WORK/program" "$FIXTURES/$program.elisa" "-O$optimization" >"$WORK/log" 2>&1 \
      || { fail "$name: not built: $(grep -v 'warning:' "$WORK/log" | head -1)"; continue; }
    elisa_run_timeout 20 "$WORK/program" >/dev/null 2>"$WORK/ledger" || fail "$name: exit $?, want 0"
    [[ "$program" == drop_hooks ]] || grep -q '^regions: [1-9][0-9]* made, 0 kept, 0 given back more than once$' "$WORK/ledger" \
      || fail "$name: $(tail -1 "$WORK/ledger")"
  done
done
[[ "$failures" -eq 0 ]] || { echo "found owner smoke: $failures failure(s)" >&2; exit 1; }
echo "found owner smoke OK: what get finds is given back once"
