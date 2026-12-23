#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Bare initializers must use the same module owner as call emission, even when
# another module declares the same name/arity with a different struct result.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/error_handling/error_calls_and_families/namespaced_operation_error_call.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-namespaced-operation.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

"$STAGE0" -emit obj -O0 -o "$WORK/stage0.o" "$FIXTURE"
cc $ELISA_LINK_EXE_FLAGS "$WORK/stage0.o" -o "$WORK/stage0"
"$STAGE1" -emit exe -O0 -o "$WORK/stage1" "$FIXTURE"
"$STAGE1" -emit llvm -O0 -o "$WORK/stage1.ll" "$FIXTURE"
must_fail rg -q '!elisa\.declined' "$WORK/stage1.ll"
"$WORK/stage0"
"$WORK/stage1"
echo "namespaced operation parity OK: native success and error fallback on both stages"
