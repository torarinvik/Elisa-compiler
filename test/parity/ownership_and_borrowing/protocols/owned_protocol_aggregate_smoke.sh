#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Ownership of an applied generic record follows its substituted fields.
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
fixtures="$root/test/parity/fixtures/owned_protocol_aggregates"
stage0="${ELISACORE_BIN:-$root/../../Go projects/Elisa-core/compiler/bin/elisac}"
stage1="${ELISA_STAGE1_BIN:-$root/bin/elisac-stage1}"
runtime="${ELISA_RUNTIME_OBJ:-$root/build/runtime/elisacore_runtime.o}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

for compiler in "$stage0" "$stage1"; do
    for optimization in -O0 -O2; do
        for fixture in explicit_transfer nested_transfer phantom_parameter; do
            "$compiler" "$optimization" -emit obj -o "$work/$fixture.o" "$fixtures/$fixture.elisa"
            clang $ELISA_LINK_EXE_FLAGS "$work/$fixture.o" "$runtime" -o "$work/$fixture"
            "$work/$fixture"
        done

        for fixture in implicit_call_copy implicit_tuple_copy implicit_record_copy repeated_field_move; do
            artifact="$work/$fixture.o"
            status=0
            "$compiler" "$optimization" -emit obj -o "$artifact" "$fixtures/$fixture.neg.elisa" >"$work/refusal.log" 2>&1 || status=$?
            if [[ "$status" -ne 1 || -e "$artifact" ]] || ! grep -Eq 'must be moved explicitly|usage facts were consumed' "$work/refusal.log"; then
                echo "$compiler $optimization did not reject $fixture for ownership (exit $status)" >&2
                cat "$work/refusal.log" >&2
                exit 1
            fi
        done
    done
done
echo 'owned protocol aggregate smoke passed'
