#!/usr/bin/env bash
# A value that only copies what it read, such as a number, a foreign handle or a view taken out
# of a local array, may leave the function that computed it from local storage. The address of
# local storage may not, also when an array or an external function carries it. Both compilers
# agree on every line; the wording of two refusals differs.
#
# Usage: test/parity/regions_and_memory/escapes_and_growth/copied_values_escape_smoke.sh
#   ELISACORE_BIN and ELISA_STAGE1_BIN override the compilers.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
export ELISA_DIAGNOSTIC_STYLE="${ELISA_DIAGNOSTIC_STYLE:-plain}"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/copied_values_escape"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-copied-values.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

for compiler in "$STAGE0" "$STAGE1"; do
  "$compiler" -emit obj -O0 -o "$WORK/case.o" "$FIXTURES/accept_copied_values.elisa" >"$WORK/out.txt" 2>&1 \
    || fail "$compiler refused copied values: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"

  status=0
  "$compiler" -emit obj -O0 -o "$WORK/refused.o" "$FIXTURES/reject_local_addresses.elisa" >"$WORK/out.txt" 2>&1 || status=$?
  lines="$(grep -v 'warning:' "$WORK/out.txt" | sed -nE 's/^.*reject_local_addresses\.elisa:([0-9]+):.*/\1/p' | sort -nu | tr '\n' ' ')"
  [[ "$status" -ne 0 && "$lines" == '19 25 30 36 ' ]] \
    || fail "$compiler exited $status on addresses of local storage; refused lines: $lines"
done

for level in O0 O2; do
  if ! "$STAGE1" -emit exe "-$level" -o "$WORK/accepted" "$FIXTURES/accept_copied_values.elisa" >"$WORK/out.txt" 2>&1; then
    fail "not built at $level: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
  elif ! elisa_run_timeout 10 "$WORK/accepted"; then
    fail "the program built at $level failed"
  fi
done

[[ "$failures" -eq 0 ]] || { echo "copied values escape smoke: $failures failure(s)" >&2; exit 1; }
echo 'copied values escape smoke OK: copies may leave, local addresses may not'
