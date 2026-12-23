#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A value of a recursive enum stands wherever another value may, and `==` between two values of an
# enum compares their fields. Stage1 only: Stage0 asks for a store in some of these places and
# compares the words of a payload.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-enum-values.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for name in recursive_enum_values recursive_enum_functions enum_equality; do
    for level in -O0 -O2; do
        source="$ROOT/test/repro/enums_and_constants/packed_and_payload_enums/$name.elisa"
        if ! "$STAGE1" "$level" -emit exe -o "$WORK/$name" "$source" > "$WORK/output" 2>&1; then
            echo "enum values smoke FAIL: $name does not build at $level" >&2
            cat "$WORK/output" >&2
            exit 1
        fi
        status=0
        "$WORK/$name" || status=$?
        [[ "$status" -eq 0 ]] || { echo "enum values smoke FAIL: $name at $level ends with $status" >&2; exit 1; }
    done
done
echo "enum values smoke PASS"
