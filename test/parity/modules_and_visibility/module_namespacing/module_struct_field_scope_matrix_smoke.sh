#!/usr/bin/env bash
# COMP-010: field-type lookup must respect module scope, nested module paths,
# and imported visibility while remaining conservative for qualified aliases.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE0="${ELISACORE_BIN:-${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}/compiler/bin/elisac}"
STAGE1_ROOT="${ELISA_STAGE1_ROOT:-$ROOT}"
STAGE1_BIN="${ELISA_STAGE1_BIN:-$STAGE1_ROOT/bin/elisac-stage1}"
FIXTURE="$ROOT/test/repro/modules_and_visibility/module_struct_fields/module_struct_field_scope_matrix.elisa"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

for tool in "$STAGE0" "$STAGE1_BIN"; do
    if [[ ! -x "$tool" ]]; then
        echo "module struct field scope matrix: missing compiler: $tool" >&2
        exit 2
    fi
done

# This source has no runtime include, so the bare object link is intentional.
"$STAGE0" -emit obj -O0 -o "$TMP_DIR/stage0.o" "$FIXTURE"
cc -o "$TMP_DIR/stage0" "$TMP_DIR/stage0.o"
ELISA_STAGE1_ROOT="$STAGE1_ROOT" ELISA_STAGE1_BIN="$STAGE1_BIN" \
    "$STAGE1_ROOT/scripts/elisac_stage1.sh" -emit exe -O0 \
    -o "$TMP_DIR/stage1" "$FIXTURE"

ELISA_STAGE1_ROOT="$STAGE1_ROOT" ELISA_STAGE1_BIN="$STAGE1_BIN" \
    "$STAGE1_ROOT/scripts/elisac_stage1.sh" -emit llvm -O0 \
    -o "$TMP_DIR/stage1.ll" "$FIXTURE"
must_fail rg -q '!elisa\.declined' "$TMP_DIR/stage1.ll"

set +e
"$TMP_DIR/stage0"
stage0_rc=$?
"$TMP_DIR/stage1"
stage1_rc=$?
set -e

if [[ "$stage0_rc" -ne 0 || "$stage1_rc" -ne 0 ]]; then
    echo "module struct field scope matrix FAILED: stage0=$stage0_rc stage1=$stage1_rc expected=0" >&2
    exit 1
fi

echo "module struct field scope matrix OK"
