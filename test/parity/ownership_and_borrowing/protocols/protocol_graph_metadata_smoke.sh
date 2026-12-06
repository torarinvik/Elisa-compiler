#!/usr/bin/env bash
# Protocol graph metadata survives parsing, and classic typestate declarations are checked:
# the probe compiles and runs, while a wrong source state, an invalid transition and a use
# after move are each rejected.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
source "$ROOT/test/parity/shared/run_timeout.sh"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-protocol-metadata.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
FIXTURE="$ROOT/test/repro/typestate_and_protocols/protocol_graph_validation/protocol_graph_codegen_probe.elisa"
elisa_run_timeout 180 env -u ELISACORE_BIN -u ELISA_CORE ELISA_STAGE1_BIN="$STAGE1" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -O0 -permissive \
    -o "$WORK/metadata" "$ROOT/test/repro/typestate_and_protocols/protocol_graph_validation/protocol_graph_metadata_probe.elisa" >"$WORK/build.log" 2>&1 || {
    cat "$WORK/build.log" >&2
    exit 1
}
elisa_run_timeout 15 "$WORK/metadata" < "$FIXTURE"
elisa_run_timeout 180 env -u ELISACORE_BIN -u ELISA_CORE ELISA_STAGE1_BIN="$STAGE1" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -O0 -o "$WORK/probe" "$FIXTURE" >"$WORK/probe.log" 2>&1 || {
    cat "$WORK/probe.log" >&2
    exit 1
}
elisa_run_timeout 15 "$WORK/probe" || { echo "protocol graph probe returned $?, want 0" >&2; exit 1; }
# Each row: variant name, text to replace in the probe, replacement, expected diagnostic.
while IFS='|' read -r variant original replacement expected; do
    python3 -c 'import sys; source = open(sys.argv[1]).read(); assert sys.argv[2] in source; open(sys.argv[4], "w").write(source.replace(sys.argv[2], sys.argv[3].replace("\\n", "\n"), 1))' \
        "$FIXTURE" "$original" "$replacement" "$WORK/$variant.elisa"
    set +e
    elisa_run_timeout 30 "$STAGE1" -emit llvm -o "$WORK/$variant.ll" "$WORK/$variant.elisa" >"$WORK/$variant.log" 2>&1
    status=$?
    set -e
    [[ "$status" -eq 1 ]] && grep -Fq "$expected" "$WORK/$variant.log" || {
        cat "$WORK/$variant.log" >&2
        echo "protocol graph $variant: expected rejection containing '$expected', got status $status" >&2
        exit 1
    }
done <<'ROWS'
wrong_state|release(move opened)|release(move initial)|expects ProtocolHandle[Open], got ProtocolHandle[Closed]
invalid_transition|transition[Closed](move file)|transition[Open](move file)|consuming protocol transition is not valid here
use_after_move|    closed: ProtocolHandle[Closed] = release(move opened)|    closed: ProtocolHandle[Closed] = release(move opened)\n    again: ProtocolHandle[Closed] = release(move opened)|cannot be used: usage facts were consumed by argument to call "release"
ROWS
echo 'Stage1 protocol metadata OK: states/edges, resolved declaration IDs, detached-metadata rejection, semantic-view preservation, typestate checks'
