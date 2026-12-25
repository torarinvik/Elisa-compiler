#!/usr/bin/env bash
# Stage beside the fixture in test/parity. Exercise exact cached lookup results at O0/O2.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"
if [[ -n "${ELISA_STAGE1_BIN:-}" ]]; then
    COMPILER="$ELISA_STAGE1_BIN"
    bash "$ROOT/scripts/assert_stage1_fresh.sh" "$COMPILER"
    RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
    ELISA_RUNTIME_OBJ="$RUNTIME_OBJ" bash "$ROOT/scripts/build_runtime_object.sh" --check
    # The program includes the whole semantic layer; optimising and emitting it on one
    # thread took most of this check. Two workers keep within the gate's core budget.
    export ELISA_STAGE1_JOBS="${ELISA_STAGE1_JOBS:-2}" ELISA_STAGE1_PARTITION_OPTIMIZE="${ELISA_STAGE1_PARTITION_OPTIMIZE:-1}"
else
    COMPILER="${ELISACORE_BIN:?Pin a fresh Stage0 oracle explicitly}"
    bash "$ROOT/scripts/assert_stage0_fresh.sh" "$COMPILER"
fi
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-pgs-memo.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
source "$ROOT/test/parity/shared/native_optional_hook_objects.sh"
# Stage0 may save an analysis checkpoint on this large program and ask for a rerun.
source "$ROOT/test/parity/shared/stage0_resumable.sh"
elisa_native_optional_hook_objects "$WORK" "$ROOT"
LINK_OBJECTS=("${ELISA_OPTIONAL_HOOK_OBJECTS[@]}")
if [[ -n "${ELISA_STAGE1_BIN:-}" ]]; then
    LINK_OBJECTS+=("$RUNTIME_OBJ")
fi
for opt in 0 2; do
    stage0_until_complete "$COMPILER" -O"$opt" -emit obj -o "$WORK/control-$opt.o" \
        "$ROOT/test/parity/regions_and_memory/automatic_memory/param_growth_lookup_memo_control.elisa" >"$WORK/compile-$opt.log" 2>&1 || {
        cat "$WORK/compile-$opt.log" >&2; exit 1;
    }
    "$CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS \
        "$WORK/control-$opt.o" "${LINK_OBJECTS[@]}" \
        -L"$ELISA_LLVM_LIBDIR" $ELISA_LLVM_LIBS \
        -Wl,-rpath,"$ELISA_LLVM_LIBDIR" $ELISA_LD_STACK_512M -o "$WORK/control-$opt"
    # The control reads rows that a pass leaves in the symbol table. A fork that runs the pass sends
    # back only its messages and types, so the control's own check runs in one process.
    ELISA_SEMANTIC_SERIAL=1 "$WORK/control-$opt"
done
echo "parameter-growth memo control OK at O0/O2: accumulator order/dedup, exact-key chain, cached misses"
