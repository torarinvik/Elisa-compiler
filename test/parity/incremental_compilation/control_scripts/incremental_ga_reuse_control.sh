#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
source "$ROOT/test/parity/shared/gate_runner/gate_shard.sh"
# A gate shard builds its share of the levels (see incremental_ga_reuse_smoke.sh).
levels="$(printf '%s\n' O0 O2 | gate_shard_lines)"
[[ -n "$levels" ]] || gate_shard_nothing_to_do "incremental GA reuse control" 2
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
source "$ROOT/test/parity/shared/run_timeout.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-incremental-ga-reuse.XXXXXX")"
source "$ROOT/test/parity/shared/control_artifacts.sh"
elisa_control_artifacts "$WORK"

for level in $levels; do
    if ! elisa_run_timeout 300 "$STAGE1" -emit exe "-$level" -o "$WORK/control-$level" "$ROOT/test/parity/incremental_compilation/control_programs/incremental_ga_reuse_control.elisa" >"$WORK/build-$level.log" 2>&1; then
        cat "$WORK/build-$level.log" >&2
        exit 1
    fi
    if ! elisa_run_timeout 30 "$WORK/control-$level" >"$WORK/run-$level.log" 2>&1; then
        cat "$WORK/run-$level.log" >&2
        echo "incremental GA reuse control FAILED at $level" >&2
        exit 1
    fi
done
echo "incremental GA reuse control OK at" $levels": warm diagnostics and canonical effect rows match cold analysis"
