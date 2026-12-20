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

lend='function `lent`: `@python_lend` is refused: '
expect_refusal pymodule_class_lend_container_field "${lend}the field it returns must be a view annotated with a region the value owns"
expect_refusal pymodule_class_lend_computed "${lend}its body must be one field of its parameter"
expect_refusal pymodule_class_lend_read_only "${lend}a \`mutable view\` result needs a \`mutable\` class parameter"
expect_refusal pymodule_class_lend_moved "${lend}it needs exactly one parameter, an exported class taken by reference"
expect_refusal pymodule_class_lend_two_parameters "${lend}it needs exactly one parameter, an exported class taken by reference"
expect_refusal pymodule_class_lend_unlocked 'function `bump`: `@python_release_gil` is refused: its class lends buffers to Python'

# What a class may keep of the memory a call lends (kept_buffers.elisa).
expect_refusal pymodule_class_keeps_view 'function `mix`: parameter `fresh` lends memory that the class taken by `mutable` reference could keep'
expect_refusal pymodule_class_keeps_container 'function `extend`: parameter `more` lends memory that the class taken by `mutable` reference could keep'
expect_refusal pymodule_class_kept_unlocked 'function `total`: parameter `bound` is a class that keeps Python'"'"'s buffers'
expect_refusal pymodule_class_kept_copy 'function `bind`: parameter `sizes` must be a number, a view of numbers, a record or a view of records'
expect_refusal pymodule_class_kept_two 'function `exchange`: has a region parameter, so it must take or return exactly one class that keeps buffers'

echo "pymodule class refusals OK"
