#!/usr/bin/env bash
# Two modules may each declare a function of the same name. A bare call takes the memory effects
# of the function it runs, not of another module's namesake: a call that leaves an arena alone
# must not make values in it unreadable, and one that empties the arena must. Likewise only a
# function that returns a view passes on what its argument borrows. Both compilers
# accept the harmless programs and refuse the same reads after a direct call; the calls
# made through a wrapper are followed by Stage1 only.
#
# Usage: test/parity/regions_and_memory/view_lifetimes/same_named_calls_smoke.sh
#   ELISACORE_BIN and ELISA_STAGE1_BIN override the compilers.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
export ELISA_DIAGNOSTIC_STYLE="${ELISA_DIAGNOSTIC_STYLE:-plain}"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/same_named_calls"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-same-named-calls.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

expect_accepted() {
  local compiler="$1" fixture="$2"
  "$compiler" -emit obj -O0 -o "$WORK/case.o" "$FIXTURES/$fixture.elisa" >"$WORK/out.txt" 2>&1 \
    || fail "$fixture: $compiler refused it: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
}

# The program Stage1 builds exits 0.
expect_run() {
  local fixture="$1"
  if ! "$STAGE1" -emit exe -O0 -o "$WORK/$fixture" "$FIXTURES/$fixture.elisa" >"$WORK/out.txt" 2>&1; then
    fail "$fixture: not built: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
  elif ! elisa_run_timeout 10 "$WORK/$fixture"; then
    fail "$fixture: the built program failed"
  fi
}

# The only errors are reads of invalidated values, at these LINE:COLUMNS places.
expect_refused_reads() {
  local compiler="$1" fixture="$2" expected="$3" status=0 actual
  "$compiler" -emit obj -O0 -o "$WORK/refused.o" "$FIXTURES/$fixture.elisa" >"$WORK/out.txt" 2>&1 || status=$?
  actual="$(grep -v 'warning:' "$WORK/out.txt" | grep -F "$fixture.elisa:" \
    | sed -E 's/^.*\.elisa:([0-9]+:[0-9-]+): value "[a-z]+" cannot be used: region dependency facts were invalidated by .*/\1/' \
    | tr '\n' ' ' || true)"
  [[ "$status" -ne 0 && "$actual" == "$expected " ]] || fail "$fixture: $compiler exited $status
  expected refused reads: $expected
  actual:                 $actual"
}

for compiler in "$STAGE0" "$STAGE1"; do
  expect_accepted "$compiler" accept_own_callback
  expect_accepted "$compiler" accept_nearer
  expect_accepted "$compiler" accept_imported
  expect_accepted "$compiler" accept_view_result
  expect_refused_reads "$compiler" reject_direct '21:13-19 31:13-19'
  expect_refused_reads "$compiler" reject_view_result '25:20-24 38:20-24 50:20-24'
done
expect_run accept_own_callback
expect_run accept_nearer
expect_run accept_imported
expect_run accept_view_result
expect_refused_reads "$STAGE1" reject_reached '46:5-11 52:5-11 58:5-11 64:5-11'
expect_refused_reads "$STAGE1" reject_farther '37:5-11 43:5-11'

[[ "$failures" -eq 0 ]] || { echo "same-named calls smoke: $failures failure(s)" >&2; exit 1; }
echo 'same-named calls smoke OK: harmless calls keep values readable, resetting calls do not'
