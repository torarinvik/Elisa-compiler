#!/usr/bin/env bash
# An enum of which a variant holds an owner of a region is an owner itself. It may be returned,
# given on, kept in other values, matched and left early, and its region is given back exactly once
# in every program of test/fixtures/enum_owners/places. The regions are counted by
# test/parity/region_ledger.sh, which also overwrites each one when it is given back.
#
# The programs of kept_until_the_end show a known limit that structs share: a value that is replaced
# does not end what it held. None may be given back twice. Every program of refused names the error
# that the check gives for it after `# want: `.
#
# Usage: test/parity/regions_and_memory/owned_regions/enum_owner_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/run_timeout.sh"
export ELISA_DIAGNOSTIC_STYLE="${ELISA_DIAGNOSTIC_STYLE:-plain}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/enum_owners"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-enum-owner.XXXXXX")"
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
run_all kept_until_the_end '[1-9][0-9]* made, [1-9][0-9]* kept'

refused=0
for source in "$FIXTURES"/refused/*.elisa; do
  refused=$((refused + 1))
  name="refused/$(basename "$source" .elisa)"
  want="$(sed -n 's/^# want: //p' "$source")"
  if elisa_run_timeout 60 "$STAGE1" -emit check "$source" >"$WORK/log" 2>&1; then
    fail "$name: accepted"
  elif [[ -z "$want" ]] || ! grep -v 'warning:' "$WORK/log" | grep -Fq -- "$want"; then
    fail "$name: refused for another reason: $(grep -v 'warning:' "$WORK/log" | head -1)"
  fi
done

[[ "$failures" -eq 0 ]] || { echo "enum owner smoke: $failures failure(s)" >&2; exit 1; }
echo "enum owner smoke OK: $programs programs, no region given back twice, $refused refused"
