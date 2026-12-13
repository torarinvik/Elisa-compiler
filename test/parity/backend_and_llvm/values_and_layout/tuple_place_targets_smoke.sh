#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
source "$ROOT/test/parity/shared/run_timeout.sh"

[[ -x "$STAGE1" ]] || { echo "tuple place targets smoke: missing Stage1 compiler: $STAGE1" >&2; exit 2; }
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-tuple-place-targets.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for optimization in 0 2; do
    output="$WORK/tuple-place-targets-O$optimization"
    log="$output.log"
    "$STAGE1" -emit exe "-O$optimization" -o "$output" "$ROOT/test/repro/structs_and_generics/struct_fields_and_tuples/tuple_place_targets.elisa" >"$log" 2>&1 || {
        echo "tuple place targets smoke: failed to compile parallel assignment to places at O$optimization" >&2
        cat "$log" >&2
        exit 1
    }
    set +e
    elisa_run_timeout 10 "$output" >"$log" 2>&1
    run_status=$?
    set -e
    [[ "$run_status" -eq 0 ]] || {
        echo "tuple place targets smoke: assertion $run_status failed at O$optimization" >&2
        cat "$log" >&2
        exit 1
    }
done

echo "tuple place targets smoke OK: element and field targets of a parallel <- take values evaluated before any store, at O0/O2"
