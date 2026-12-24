#!/usr/bin/env bash
# A match may look at an owner where it is: in a local, a parameter, a field, an optional. The arms
# of `match move held:` own what they matched, whether they name it, take it apart, hand it on,
# raise, or bind nothing. Either way the region is given back exactly once, in every program of
# test/fixtures/unwritten_owners/matched/places. The regions are counted by
# test/parity/region_ledger.sh, which also overwrites each one when it is given back. The forms that
# are refused are read by unwritten_owner_smoke.sh.
#
# The programs of matched/kept_until_the_end show a known limit: a stored error union does not end
# the owner in it, so its regions stay until the program ends. None may be given back twice.
#
# Usage: test/parity/regions_and_memory/owned_regions/matched_owner_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/unwritten_owners/matched"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-matched-owner.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

# Runs every program of the folder $1, whose ledger must end in a line that matches $2.
programs=0
run_all() {
  local source optimization name
  for source in "$FIXTURES/$1"/*.elisa; do
    programs=$((programs + 1))
    for optimization in 0 2; do
      name="$1/$(basename "$source" .elisa) -O$optimization"
      bash "$ROOT/test/parity/region_ledger.sh" "$WORK/program" "$source" "-O$optimization" >"$WORK/log" 2>&1 \
        || { fail "$name: not built: $(grep -v 'warning:' "$WORK/log" | head -1)"; continue; }
      elisa_run_timeout 20 "$WORK/program" >/dev/null 2>"$WORK/ledger" || fail "$name: exit $?, want 0"
      grep -Eq "^regions: $2, 0 given back more than once$" "$WORK/ledger" || fail "$name: $(tail -1 "$WORK/ledger")"
    done
  done
}
run_all places '[1-9][0-9]* made, 0 kept'
run_all kept_until_the_end '([1-9][0-9]*) made, \1 kept'
[[ "$failures" -eq 0 ]] || { echo "matched owner smoke: $failures failure(s)" >&2; exit 1; }
echo "matched owner smoke OK: $programs programs, no region given back twice"
