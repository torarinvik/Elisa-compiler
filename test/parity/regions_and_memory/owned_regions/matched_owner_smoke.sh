#!/usr/bin/env bash
# A match may look at an owner where it is: in a local, a parameter, a field, an optional. The arms
# of `match move held:` own what they matched, whether they name it, take it apart, hand it on,
# raise, or bind nothing. Either way the region is given back exactly once, in every program of
# test/fixtures/unwritten_owners/matched/places. The regions are counted by
# test/parity/region_ledger.sh, which also overwrites each one when it is given back. The forms that
# are refused are read by unwritten_owner_smoke.sh.
#
# Usage: test/parity/regions_and_memory/owned_regions/matched_owner_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/unwritten_owners/matched/places"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-matched-owner.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

programs=0
for source in "$FIXTURES"/*.elisa; do
  programs=$((programs + 1))
  for optimization in 0 2; do
    name="$(basename "$source" .elisa) -O$optimization"
    bash "$ROOT/test/parity/region_ledger.sh" "$WORK/program" "$source" "-O$optimization" >"$WORK/log" 2>&1 \
      || { fail "$name: not built: $(grep -v 'warning:' "$WORK/log" | head -1)"; continue; }
    elisa_run_timeout 20 "$WORK/program" >/dev/null 2>"$WORK/ledger" || fail "$name: exit $?, want 0"
    grep -q '^regions: [1-9][0-9]* made, 0 kept, 0 given back more than once$' "$WORK/ledger" \
      || fail "$name: $(tail -1 "$WORK/ledger")"
  done
done
[[ "$failures" -eq 0 ]] || { echo "matched owner smoke: $failures failure(s)" >&2; exit 1; }
echo "matched owner smoke OK: $programs programs give every region back once"
