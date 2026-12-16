#!/usr/bin/env bash
# Labels on a call through a receiver name the callee's parameters, not positions after the
# receiver: any order, beside positional arguments, with defaults left out.
#
# Usage: test/parity/backend_and_llvm/values_and_layout/labelled_receiver_calls_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURE="$ROOT/test/fixtures/labelled_receiver_calls/receiver_labels.elisa"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-receiver-labels.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
for level in O0 O2; do
  if ! "$STAGE1" -emit exe "-$level" -o "$WORK/labels" "$FIXTURE" >"$WORK/out.txt" 2>&1; then
    echo "FAIL not built at $level: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)" >&2
    failures=$((failures + 1))
    continue
  fi
  status=0
  elisa_run_timeout 10 "$WORK/labels" || status=$?
  [[ "$status" -eq 0 ]] || { echo "FAIL call $status bound its arguments wrongly at $level" >&2; failures=$((failures + 1)); }
done

[[ "$failures" -eq 0 ]] || exit 1
echo 'labelled receiver calls smoke OK: labels name parameters'
