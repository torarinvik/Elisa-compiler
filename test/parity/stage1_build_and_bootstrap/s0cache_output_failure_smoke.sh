#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
python3 "$ROOT/test/parity/stage1_build_and_bootstrap/s0cache_output_failure_cases.py" "$ROOT/tools/s0cache"
python3 "$ROOT/test/parity/stage1_build_and_bootstrap/s0cache_oracle_environment.py" "$ROOT/tools/s0cache"
python3 "$ROOT/test/parity/stage1_build_and_bootstrap/s0cache_rejection_replay.py" "$ROOT/tools/s0cache"
python3 "$ROOT/test/parity/stage1_build_and_bootstrap/s0cache_in_process_answer.py" "$ROOT/tools/s0cache"
python3 "$ROOT/test/parity/stage1_build_and_bootstrap/s0cache_key_cases.py" "$ROOT/tools/s0cache"

# The wrapper removes the gate's variables from Stage0's environment, for compiles and test runs,
# because neither Stage0 nor a test program here reads them. One starting to read a name would
# silently lose it, so Stage0's source and this repository's programs are checked too.
harness_names='"ELISA_(GATE_|S0_|REMOTE_|FAST_CHECK_|JOBS"|INTERNAL_JOBS"|NPROC")'
read_by_programs="$(grep -rlE "$harness_names" --include='*.elisa' "$ROOT" 2>/dev/null || true)"
if [[ -n "$read_by_programs" ]]; then
  echo "s0cache removes variables that these programs read: $read_by_programs" >&2
  exit 1
fi
stage0_source="${ELISA_STAGE0_SOURCE_ROOT:-${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}/compiler}"
if [[ -d "$stage0_source/src" ]]; then
  read_names="$(grep -rhoE "$harness_names" \
    --include='*.go' "$stage0_source/src" "$stage0_source/cmd" 2>/dev/null | sort -u || true)"
  if [[ -n "$read_names" ]]; then
    echo "s0cache removes variables Stage0 now reads: $read_names" >&2
    exit 1
  fi
else
  echo "s0cache: Stage0 source not found at $stage0_source; its variables were not checked"
fi
