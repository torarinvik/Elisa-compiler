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

failures=()
fail() { failures+=("$1"); echo "JSON opaque DOM smoke: $1" >&2; [[ $# -lt 2 ]] || cat "$2" >&2; }

for optimization in 0 2; do
    executable="$WORK/json_safe_api-O$optimization"
    if ! "$STAGE1" -emit exe "-O$optimization" -o "$executable" "$PROGRAMS/json_safe_api.elisa" >"$executable.compile.log" 2>&1; then
        fail "the safe API does not compile at O$optimization" "$executable.compile.log"
        continue
    fi
    run_status=0
    elisa_run_timeout 10 "$executable" >"$executable.run.log" 2>&1 || run_status=$?
    [[ "$run_status" -eq 0 ]] || fail "valid parse/access/write failed (status $run_status) at O$optimization" "$executable.run.log"
done

for fixture in json_forge_private json_raw_pointer_helper; do
    log="$WORK/$fixture.log"
    if "$STAGE1" -emit llvm -o "$WORK/$fixture.ll" "$PROGRAMS/$fixture.elisa" >"$log" 2>&1; then
        fail "forbidden raw DOM access in $fixture was accepted"
        continue
    fi
    rg -Fq 'is private to module' "$log" || fail "$fixture was refused without the expected privacy diagnostic" "$log"
done

[[ "${#failures[@]}" == 0 ]] || { printf 'JSON opaque DOM smoke: %s failure(s):\n' "${#failures[@]}" >&2; printf '  %s\n' "${failures[@]}" >&2; exit 1; }
echo "JSON opaque DOM smoke OK: parser-produced values remain usable at O0/O2; forged variants and raw pointer helpers are private"
