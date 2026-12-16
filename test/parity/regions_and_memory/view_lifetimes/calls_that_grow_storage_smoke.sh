#!/usr/bin/env bash
# A view of an array is stale once a called function has grown that array, and a view a function
# returns borrows from the array it was given. Both hold however the call names the function:
# through its module, a nested module, an alias, labels or type arguments, or bare beside another
# module's function of the same name; and wherever in an expression the call stands. Both
# compilers refuse the same reads with the same words, and keep the view readable when the
# function that runs leaves the array alone.
#
# Usage: test/parity/regions_and_memory/view_lifetimes/calls_that_grow_storage_smoke.sh
#   ELISACORE_BIN and ELISA_STAGE1_BIN override the compilers.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
export ELISA_DIAGNOSTIC_STYLE="${ELISA_DIAGNOSTIC_STYLE:-plain}"
STAGE0="${ELISACORE_BIN:-${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}/compiler/bin/elisac}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/semantic/calls_that_grow_storage"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-calls-that-grow.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

# COMPILER's errors in FIXTURE as `LINE:COLUMNS: message`, written to OUTPUT.
errors_of() {
  local compiler="$1" fixture="$2" output="$3"
  if "$compiler" -emit obj -O0 -o "$WORK/case.o" "$FIXTURES/$fixture.elisa" >"$WORK/out.txt" 2>&1; then
    fail "$fixture: $compiler accepted it"
  fi
  { grep -v 'warning:' "$WORK/out.txt" | grep -F "$fixture.elisa:" || true; } | sed -E 's/^.*\.elisa://' >"$output"
}

# Both compilers print the same errors, each a read of a stale view, on exactly these lines.
expect_stale_reads() {
  local fixture="$1" expected="$2" actual
  errors_of "$STAGE0" "$fixture" "$WORK/stage0.txt"
  errors_of "$STAGE1" "$fixture" "$WORK/stage1.txt"
  diff "$WORK/stage0.txt" "$WORK/stage1.txt" >&2 || fail "$fixture: the compilers differ (< Stage0, > Stage1)"
  actual="$(sed -nE 's/^([0-9]+):.*storage dependency facts were invalidated by .*/\1/p' "$WORK/stage0.txt" | tr '\n' ' ')"
  [[ "$actual" == "$expected " ]] || fail "$fixture: expected stale reads on lines $expected, found $actual"
}

expect_stale_reads reject_growth '12 18 24 30 36 49 66'
expect_stale_reads reject_returned_view '21 27 34'
expect_stale_reads reject_in_expressions \
  '29 35 37 46 51 60 69 76 84 95 103 108 113 119 124 131 137 143 149 156 164'

"$STAGE0" -emit obj -O0 -o "$WORK/case.o" "$FIXTURES/accept_harmless.elisa" >"$WORK/out.txt" 2>&1 \
  || fail "accept_harmless: Stage0 refused it: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
if ! "$STAGE1" -emit exe -O0 -o "$WORK/harmless" "$FIXTURES/accept_harmless.elisa" >"$WORK/out.txt" 2>&1; then
  fail "accept_harmless: not built: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
elif ! elisa_run_timeout 10 "$WORK/harmless"; then
  fail 'accept_harmless: the built program failed'
fi

[[ "$failures" -eq 0 ]] || { echo "calls that grow storage smoke: $failures failure(s)" >&2; exit 1; }
echo 'calls that grow storage smoke OK: views end with the growth of their array and only then'
