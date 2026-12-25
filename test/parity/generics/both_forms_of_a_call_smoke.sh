#!/usr/bin/env bash
# `first.max(second)` runs the function that `max(first, second)` runs. The program tries pairs of
# functions that share a name, in both orders, and ends with the number of the first pair whose
# two calls differ.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/functions_and_calls/overloads_and_arguments/both_forms_of_a_call.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-both-forms.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for level in -O0 -O2; do
    bash "$STAGE1" "$level" -emit exe -o "$WORK/program" "$FIXTURE" > "$WORK/build.log" 2>&1 \
        || { cat "$WORK/build.log" >&2; echo "both forms of a call smoke FAIL: no program at $level" >&2; exit 1; }
    status=0
    "$WORK/program" || status=$?
    [[ "$status" == 0 ]] || { echo "both forms of a call smoke FAIL: exit $status at $level" >&2; exit 1; }
done
echo "both forms of a call smoke OK"
