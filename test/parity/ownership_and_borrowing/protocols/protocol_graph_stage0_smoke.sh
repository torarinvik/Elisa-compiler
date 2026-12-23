#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Stage0-only milestone. Do not present this as Stage1 parity.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE0="${ELISACORE_BIN:?set ELISACORE_BIN to the protocol-graph Stage0 compiler}"
source "$ROOT/test/parity/shared/run_timeout.sh"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-protocol-graph.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
FIXTURE="$ROOT/test/repro/typestate_and_protocols/protocol_graph_validation/protocol_graph_codegen_probe.elisa"
elisa_run_timeout 30 "$STAGE0" -emit llvm -o "$WORK/protocol.ll" "$FIXTURE"
must_fail rg -q '!elisa\.declined' "$WORK/protocol.ll"
# Each state is its own specialization, named the way Stage0 names every generic
# instance: the base name, `$generic_v1$`, and a SHA-256 of its structural identity
# (Elisa-core docs/generic-symbol-identity-20261019.md). Closed and Open must be two
# distinct types that are both a bare i64, with no state tag.
[[ "$(rg -c '^%"?ProtocolHandle' "$WORK/protocol.ll")" == 2 ]] || failed_here
[[ "$(rg -c '^%"ProtocolHandle\$generic_v1\$[0-9a-f]{64}" = type \{ i64 \}$' "$WORK/protocol.ll")" == 2 ]] || failed_here
[[ "$(rg -o -r '$1 $2' '^define %"(ProtocolHandle\$generic_v1\$[0-9a-f]{64})" @acquire\(%"(ProtocolHandle\$generic_v1\$[0-9a-f]{64})"' "$WORK/protocol.ll" | awk '$1 != $2' | wc -l | tr -d ' ')" == 1 ]] || failed_here
for optimization in 0 2; do
    elisa_run_timeout 30 "$STAGE0" -emit c-archive "-O$optimization" -o "$WORK/protocol.a" "$FIXTURE"
    elisa_run_timeout 30 "${ELISA_CLANG:-clang}" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/protocol" "$WORK/protocol.a"
    elisa_run_timeout 10 "$WORK/protocol"
done
FIXTURE="$ROOT/test/repro/typestate_and_protocols/protocol_graph_validation/protocol_graph_descendant_codegen_probe.elisa"
for optimization in 0 2; do
    elisa_run_timeout 30 "$STAGE0" -emit c-archive "-O$optimization" -o "$WORK/descendant.a" "$FIXTURE"
    elisa_run_timeout 30 "${ELISA_CLANG:-clang}" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/descendant" "$WORK/descendant.a"
    elisa_run_timeout 10 "$WORK/descendant"
done
echo 'Stage0 protocol graph OK: independent operations, payload round trip, tag-free layout at O0/O2'
