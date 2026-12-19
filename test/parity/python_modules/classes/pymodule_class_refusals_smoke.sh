#!/usr/bin/env bash
# Each refused exported class names its reason, in the manifest and in the C shim alike.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

expect_refusal() {
    local fixture="$1" expected="$2" mode
    for mode in pymodule pymodule-c; do
        if bash "$ROOT/scripts/elisac_stage1.sh" -emit "$mode" -o "$WORK/out" \
            "$ROOT/test/repro/python_modules/owned_classes/$fixture.elisa" >"$WORK/stdout" 2>"$WORK/stderr"; then
            echo "pymodule class refusals smoke FAILED ($fixture unexpectedly compiled with -emit $mode)" >&2
            exit 1
        fi
        if ! grep -Fq "$expected" "$WORK/stderr"; then
            echo "pymodule class refusals smoke FAILED ($fixture, -emit $mode): expected '$expected', got:" >&2
            cat "$WORK/stderr" >&2
            exit 1
        fi
    done
}

expect_refusal pymodule_class_unowned_storage 'class `Log`: field `lines` keeps storage the value does not own'
expect_refusal pymodule_class_not_struct 'class `Width`: its target must name a struct'
expect_refusal pymodule_class_name_taken 'class `point`: another export of the module has the same Python name'

echo "pymodule class refusals OK"
