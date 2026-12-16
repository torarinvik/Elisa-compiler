#!/usr/bin/env bash
# A record may hold a plain reference to text it does not own (`source: u8&`). A view of that
# text does not depend on the record: growing an array of the record, directly or in a called
# function, leaves it readable. A view of an array the record owns does depend on that array,
# also when the view comes out of a `get … else`. Both compilers agree on every read.
#
# Usage: test/parity/regions_and_memory/view_lifetimes/referenced_text_views_smoke.sh
#   ELISACORE_BIN and ELISA_STAGE1_BIN override the compilers.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
export ELISA_DIAGNOSTIC_STYLE="${ELISA_DIAGNOSTIC_STYLE:-plain}"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/referenced_text_views"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-referenced-text.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

for compiler in "$STAGE0" "$STAGE1"; do
  "$compiler" -emit obj -O0 -o "$WORK/case.o" "$FIXTURES/accept_referenced_text.elisa" >"$WORK/out.txt" 2>&1 \
    || fail "$compiler refused views of referenced text: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"

  status=0
  "$compiler" -emit obj -O0 -o "$WORK/refused.o" "$FIXTURES/reject_owned_bytes.elisa" >"$WORK/out.txt" 2>&1 || status=$?
  actual="$(grep -v 'warning:' "$WORK/out.txt" | grep -F 'reject_owned_bytes.elisa:' \
    | sed -E 's/^.*\.elisa:([0-9]+:[0-9-]+): view "text" cannot be used: storage dependency facts were invalidated by .*/\1/' \
    | tr '\n' ' ' || true)"
  [[ "$status" -ne 0 && "$actual" == '34:16-20 40:16-20 46:16-20 ' ]] \
    || fail "$compiler exited $status on views of owned bytes; refused reads: $actual"
done

for level in O0 O2; do
  if ! "$STAGE1" -emit exe "-$level" -o "$WORK/accepted" "$FIXTURES/accept_referenced_text.elisa" >"$WORK/out.txt" 2>&1; then
    fail "not built at $level: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
  elif ! elisa_run_timeout 10 "$WORK/accepted"; then
    fail "the program built at $level failed"
  fi
done

[[ "$failures" -eq 0 ]] || { echo "referenced text views smoke: $failures failure(s)" >&2; exit 1; }
echo 'referenced text views smoke OK: referenced text stays readable, owned bytes do not'
