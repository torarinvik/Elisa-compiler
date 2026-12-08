#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
python3 "$ROOT/test/parity/stage1_build_and_bootstrap/s0cache_output_failure_cases.py" "$ROOT/tools/s0cache"
python3 "$ROOT/test/parity/stage1_build_and_bootstrap/s0cache_oracle_environment.py" "$ROOT/tools/s0cache"
python3 "$ROOT/test/parity/stage1_build_and_bootstrap/s0cache_rejection_replay.py" "$ROOT/tools/s0cache"

# The wrapper removes the gate's variables from Stage0's environment because Stage0 reads none
# of them. Stage0 starting to read one would silently lose it, so its source is checked too.
stage0_source="${ELISA_STAGE0_SOURCE_ROOT:-${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}/compiler}"
if [[ -d "$stage0_source/src" ]]; then
  read_names="$(grep -rhoE '"ELISA_(GATE_|S0_|REMOTE_|JOBS"|INTERNAL_JOBS"|NPROC")' \
    --include='*.go' "$stage0_source/src" "$stage0_source/cmd" 2>/dev/null | sort -u || true)"
  if [[ -n "$read_names" ]]; then
    echo "s0cache removes variables Stage0 now reads: $read_names" >&2
    exit 1
  fi
else
  echo "s0cache: Stage0 source not found at $stage0_source; its variables were not checked"
fi
