#!/usr/bin/env bash
# The JSON library's handles read and write a parsed document, and its raw nodes stay private.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
source "$ROOT/test/parity/shared/run_timeout.sh"

[[ -x "$STAGE1" ]] || { echo "JSON opaque DOM smoke: missing stage1 compiler: $STAGE1" >&2; exit 2; }
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-json-opaque.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
ulimit -c 0 || true

PROGRAMS="$ROOT/test/repro/collections/fixed_arrays_json_and_queries"

for optimization in 0 2; do
    executable="$WORK/json_safe_api-O$optimization"
    if ! "$STAGE1" -emit exe "-O$optimization" -o "$executable" "$PROGRAMS/json_safe_api.elisa" >"$executable.compile.log" 2>&1; then
        echo "JSON opaque DOM smoke: the safe API does not compile at O$optimization" >&2
        cat "$executable.compile.log" >&2
        exit 1
    fi
    run_status=0
    elisa_run_timeout 10 "$executable" >"$executable.run.log" 2>&1 || run_status=$?
    [[ "$run_status" -eq 0 ]] || { echo "JSON opaque DOM smoke: valid parse/access/write failed (status $run_status) at O$optimization" >&2; cat "$executable.run.log" >&2; exit 1; }
done

for fixture in json_forge_private json_raw_pointer_helper; do
    log="$WORK/$fixture.log"
    if "$STAGE1" -emit llvm -o "$WORK/$fixture.ll" "$PROGRAMS/$fixture.elisa" >"$log" 2>&1; then
        echo "JSON opaque DOM smoke: forbidden raw DOM access in $fixture was accepted" >&2
        exit 1
    fi
    rg -Fq 'is private to module' "$log" || { echo "JSON opaque DOM smoke: $fixture was refused without the expected privacy diagnostic" >&2; cat "$log" >&2; exit 1; }
done

echo "JSON opaque DOM smoke OK: parser-produced values remain usable at O0/O2; forged variants and raw pointer helpers are private"
