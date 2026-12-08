#!/usr/bin/env bash
# Builds and runs each ownership probe, which includes the compiler's own semantic sources.
#
# gate-shards: 4, at most 8 — every probe is a whole-compiler build, so the gate runs the probe
# list as 4 checks of a quarter of the probes each, and a wide pool as one check per probe
# (gate_shard.sh in test/parity/shared/gate_runner).
# Probes named on the command line all run.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
source "$ROOT/test/parity/shared/run_timeout.sh"
source "$ROOT/test/parity/shared/gate_runner/gate_shard.sh"
if [[ $# -eq 0 ]]; then
    all_probes=(ownership_control_flow_probe ownership_dead_paths_probe ownership_while_paths_probe ownership_for_paths_probe protocol_transition_eligibility_probe protocol_module_authority_probe derived_rule_identity_probe derived_snapshot_predicate_probe)
    shard_probes="$(printf '%s\n' "${all_probes[@]}" | gate_shard_lines)"
    [[ -n "$shard_probes" ]] || gate_shard_nothing_to_do "ownership control flow" "${#all_probes[@]}"
    # shellcheck disable=SC2086 # probe names hold no spaces
    set -- $shard_probes
fi
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-owner-cfg.XXXXXX")"
cleanup() {
    rm -f "$WORK/probe" "$WORK/build.log"
    rmdir "$WORK"
}
trap cleanup EXIT
for fixture in "$@"; do
elisa_run_timeout 180 env -u ELISACORE_BIN -u ELISA_CORE ELISA_STAGE1_BIN="$STAGE1" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -O0 -permissive \
    -o "$WORK/probe" "$ROOT/test/repro/ownership_and_borrowing/control_flow_ownership/$fixture.elisa" >"$WORK/build.log" 2>&1 || {
    tail -100 "$WORK/build.log" >&2
    exit 1
}
elisa_run_timeout 15 "$WORK/probe" || {
    status=$?
    echo "$fixture failed with status $status" >&2
    exit "$status"
}
done
echo "Ownership CFG observations pass: $*"
