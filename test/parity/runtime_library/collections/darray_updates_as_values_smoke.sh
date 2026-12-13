#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
source "$ROOT/test/parity/shared/run_timeout.sh"

[[ -x "$STAGE1" ]] || { echo "darray updates as values smoke: missing Stage1 compiler: $STAGE1" >&2; exit 2; }
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-darray-updates-as-values.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for optimization in 0 2; do
    output="$WORK/darray-updates-as-values-O$optimization"
    log="$output.log"
    "$STAGE1" -emit exe "-O$optimization" -o "$output" "$ROOT/test/repro/collections/dynamic_arrays_and_dictionaries/darray_updates_as_values.elisa" >"$log" 2>&1 || {
        echo "darray updates as values smoke: failed to compile in-place darray updates used as values at O$optimization" >&2
        cat "$log" >&2
        exit 1
    }
    set +e
    elisa_run_timeout 10 "$output" >"$log" 2>&1
    run_status=$?
    set -e
    [[ "$run_status" -eq 0 ]] || {
        echo "darray updates as values smoke: assertion $run_status failed at O$optimization" >&2
        cat "$log" >&2
        exit 1
    }
done

echo "darray updates as values smoke OK: in-place darray updates used as values update their receiver, at O0/O2"
