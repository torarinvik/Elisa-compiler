#!/usr/bin/env bash
# An owner that is given to a generic function, or given on inside one, needs `move`, wherever it
# comes from: without it two holders would end it. Each program of
# test/fixtures/owners_given_on/moved keeps the owner after the call, and gives every region back
# once: test/parity/region_ledger.sh counts them and overwrites each one that is given back. The
# program of the same name in test/fixtures/owners_given_on/refused leaves `move` out, and is an
# error that says to write it. A `lmut` parameter gives the owner back, and needs no `move`.
# Neither does the result of an arm that a pattern took out of a call.
#
# Usage: test/parity/regions_and_memory/owned_regions/given_owner_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/run_timeout.sh"
export ELISA_DIAGNOSTIC_STYLE="${ELISA_DIAGNOSTIC_STYLE:-plain}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/owners_given_on"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-given-owner.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }
errors() { grep -E '\.elisa:[0-9]+' "$WORK/log" | grep -v 'warning:' || true; }

# check_ended FOLDER/NAME: the program answers 0 and gives every region back once.
check_ended() {
  local optimization
  for optimization in 0 2; do
    bash "$ROOT/test/parity/region_ledger.sh" "$WORK/program" "$FIXTURES/$1.elisa" "-O$optimization" >"$WORK/log" 2>&1 \
      || { fail "$1 -O$optimization: not built: $(errors | head -1)"; continue; }
    elisa_run_timeout 20 "$WORK/program" >/dev/null 2>"$WORK/ledger" || fail "$1 -O$optimization: exit $?, want 0"
    grep -Eq '^regions: [1-9][0-9]* made, 0 kept, 0 given back more than once$' "$WORK/ledger" \
      || fail "$1 -O$optimization: $(tail -1 "$WORK/ledger")"
  done
}

programs=0
for source in "$FIXTURES"/moved/*.elisa; do
  programs=$((programs + 1))
  name="$(basename "$source" .elisa)"
  check_ended "moved/$name"
  if "$STAGE1" -emit obj -O0 -o "$WORK/program.o" "$FIXTURES/refused/$name.elisa" >"$WORK/log" 2>&1; then
    fail "refused/$name: accepted"
  elif ! errors | grep -q '`move\|must be moved explicitly'; then
    fail "refused/$name: refused for another reason: $(errors | head -1)"
  fi
done
for source in "$FIXTURES"/lent/*.elisa; do
  check_ended "lent/$(basename "$source" .elisa)"
done

[[ "$programs" -gt 0 ]] || fail "no programs in $FIXTURES"
[[ "$failures" -eq 0 ]] || { echo "given owner smoke: $failures failure(s)" >&2; exit 1; }
echo "given owner smoke OK: $programs programs give each region back once with \`move\`, and are refused without it"
