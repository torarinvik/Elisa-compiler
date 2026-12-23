#!/usr/bin/env bash
# An extern whose result is a function, `extern c_choose(which: i32) -> fn(i32) -> i32`. The
# declaration must keep the whole signature: without it every caller of the extern was declined.
#
# Usage: test/parity/backend_and_llvm/export_abi/extern_function_results_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURE="$ROOT/test/fixtures/function_value_tags/extern_results.elisa"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-extern-results.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

for level in O0 O2; do
  if ! "$STAGE1" -emit obj "-$level" -o "$WORK/results.o" "$FIXTURE" >"$WORK/out.txt" 2>&1; then
    fail "no object at $level: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
    continue
  fi
  if ! clang $ELISA_LINK_EXE_FLAGS -o "$WORK/results" "${FIXTURE%.elisa}.c" "$WORK/results.o" >"$WORK/out.txt" 2>&1; then
    fail "not linked at $level: $(head -1 "$WORK/out.txt")"
    continue
  fi
  status=0
  elisa_run_timeout 10 "$WORK/results" || status=$?
  [[ "$status" -eq 0 ]] || fail "wrong result at $level (exit $status)"
done

[[ "$failures" -eq 0 ]] || exit 1
echo 'extern function results smoke OK: functions returned by C are kept, passed on and called'
