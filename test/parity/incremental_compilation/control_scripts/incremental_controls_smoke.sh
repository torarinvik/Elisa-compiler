#!/usr/bin/env bash
# The incremental-compilation controls (name uniqueness, prior-key index, snapshot codec and
# global-authority reuse), built as one program at -O0 and -O2 and run.
# gate-shards: 2, at most 2 — the gate builds and runs each optimisation level as a check of
# its own.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
source "$ROOT/test/parity/shared/gate_runner/gate_shard.sh"
levels="$(printf '%s\n' O0 O2 | gate_shard_lines)"
[[ -n "$levels" ]] || gate_shard_nothing_to_do "incremental controls" 2
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
source "$ROOT/test/parity/shared/run_timeout.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-incremental-controls.XXXXXX")"
source "$ROOT/test/parity/shared/control_artifacts.sh"
elisa_control_artifacts "$WORK"

for level in $levels; do
    # The codec control checks contract-guarded decoding, so contracts stay on.
    if ! ELISACORE_FORCE_CONTRACTS=1 elisa_run_timeout 300 "$STAGE1" -emit exe "-$level" -o "$WORK/control-$level" "$ROOT/test/parity/incremental_compilation/control_programs/incremental_controls.elisa" >"$WORK/build-$level.log" 2>&1; then
        cat "$WORK/build-$level.log" >&2
        exit 1
    fi
    if ! elisa_run_timeout 60 "$WORK/control-$level" >"$WORK/run-$level.log" 2>&1; then
        cat "$WORK/run-$level.log" >&2
        echo "incremental controls FAILED at $level" >&2
        exit 1
    fi
    sed "s/^/$level: /" "$WORK/run-$level.log"
done
