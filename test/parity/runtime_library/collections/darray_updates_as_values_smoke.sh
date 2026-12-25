#!/usr/bin/env bash
# The darray methods that update their receiver in place, used as values, `push` of a whole sequence, which
# adds each of its elements, a spread in the list given to `extend`, and a comprehension lent as a list. Each program checks itself and exits with 0.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
source "$ROOT/test/parity/shared/run_timeout.sh"

[[ -x "$STAGE1" ]] || { echo "darray updates as values smoke: missing Stage1 compiler: $STAGE1" >&2; exit 2; }
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-darray-updates-as-values.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for program in darray_updates_as_values push_adds_each_element spread_in_extend comprehension_lent_as_list; do
    for optimization in 0 2; do
        output="$WORK/$program-O$optimization"
        log="$output.log"
        "$STAGE1" -emit exe "-O$optimization" -o "$output" "$ROOT/test/repro/collections/dynamic_arrays_and_dictionaries/$program.elisa" >"$log" 2>&1 || {
            echo "darray updates as values smoke: failed to compile $program at O$optimization" >&2
            cat "$log" >&2
            exit 1
        }
        set +e
        elisa_run_timeout 10 "$output" >"$log" 2>&1
        run_status=$?
        set -e
        [[ "$run_status" -eq 0 ]] || {
            echo "darray updates as values smoke: assertion $run_status of $program failed at O$optimization" >&2
            cat "$log" >&2
            exit 1
        }
    done
done

echo "darray updates as values smoke OK: in-place darray updates used as values update their receiver, a pushed sequence and a spread add each element, and a comprehension is lent as a list, at O0/O2"
