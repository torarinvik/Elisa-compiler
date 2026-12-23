#!/usr/bin/env bash
# Stage0/stage1 parity for a postfix numeric cast whose receiver is a value-if.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE0="${ELISACORE_BIN:-$REPO_ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$REPO_ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="$REPO_ROOT/scripts/elisac_stage1.sh"
source "$REPO_ROOT/scripts/platform.sh"
FIXTURE="$REPO_ROOT/test/repro/control_flow_and_patterns/loops_blocks_and_conditionals/conditional_postfix_float_cast.elisa"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

"$STAGE0" -emit obj -O0 -o "$TMP_DIR/stage0.o" "$FIXTURE" >"$TMP_DIR/stage0.log" 2>&1
"$STAGE1" -emit obj -O0 -o "$TMP_DIR/stage1.o" "$FIXTURE" >"$TMP_DIR/stage1.log" 2>&1

"$ELISA_LLVM_BIN_DIR/llvm-nm" -g --defined-only "$TMP_DIR/stage0.o" | grep -E '(^|[ _])conditional_rate$' >/dev/null
"$ELISA_LLVM_BIN_DIR/llvm-nm" -g --defined-only "$TMP_DIR/stage1.o" | grep -E '(^|[ _])conditional_rate$' >/dev/null
if "$ELISA_LLVM_BIN_DIR/llvm-nm" --undefined-only "$TMP_DIR/stage1.o" | grep -E '(^|[ _])conditional_rate$' >/dev/null; then
    echo "conditional-postfix-float-cast smoke FAILED: stage1 left the local callee unresolved" >&2
    exit 1
fi
echo "conditional-postfix-float-cast smoke OK: stage0 and stage1 emit the local callee"
