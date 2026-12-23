#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
STAGE0="${ELISA_STAGE0_BIN:-${ELISACORE_BIN:-$HOME/.elisac/elisac-stage0}}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"

if [[ ! -x "$STAGE0" || ! -x "$STAGE1" || ! -x "$CLANG" || ! -f "$RUNTIME_OBJ" ]]; then
    echo "fn-typed extern struct-ref smoke FAIL (stage0/stage1/clang/runtime unavailable)" >&2
    exit 1
fi

SOURCE="$ROOT/test/repro/foreign_interfaces/extern_functions/extern_fn_struct_ref.elisa"
"$STAGE0" -emit obj -o "$WORK/stage0.o" "$SOURCE"
"$STAGE1" -emit obj -o "$WORK/stage1.o" "$SOURCE"

# The callbacks are not invoked here; these stubs prove that both generated objects expose
# the same pointer-shaped C ABI and that the calls were emitted rather than declined.
printf '%s\n' \
    'int register_callback(void *handler, int count) { return handler != 0 && count == 1 ? 0 : 1; }' \
    'int register_callback_pair(void *handler) { return handler != 0 ? 0 : 1; }' \
    | "$CLANG" -x c -c -o "$WORK/stub.o" -
# -dead_strip, as every other smoke links the runtime object: its unreferenced
# native-callback shims name symbols no program here defines, and without the
# strip the link fails on them before the test runs at all.
"$CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/stage0" "$WORK/stage0.o" "$WORK/stub.o" "$RUNTIME_OBJ"
"$CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/stage1" "$WORK/stage1.o" "$WORK/stub.o" "$RUNTIME_OBJ"

set +e
"$WORK/stage0"
stage0_result=$?
"$WORK/stage1"
stage1_result=$?
set -e
[[ "$stage0_result" -eq 42 && "$stage1_result" -eq 42 ]] || failed_here

# Stage1's translator-facing ABI also accepts the nullable form emitted for a
# C function pointer. Exercise the callback from C so a pointer-to-slot mistake
# cannot pass merely because the first argument is non-null.
OPTIONAL_SOURCE="$ROOT/test/repro/foreign_interfaces/extern_functions/extern_nullable_fn_param.elisa"
"$STAGE1" -emit obj -o "$WORK/optional-callback.o" "$OPTIONAL_SOURCE"
printf '%s\n' \
    'void invoke_optional_callback(void *item, void (*handler)(void *)) { handler(item); }' \
    | "$CLANG" -x c -c -o "$WORK/optional-callback-stub.o" -
"$CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/optional-callback" \
    "$WORK/optional-callback.o" "$WORK/optional-callback-stub.o" "$RUNTIME_OBJ"
set +e
"$WORK/optional-callback"
optional_callback_result=$?
set -e
[[ "$optional_callback_result" -eq 42 ]] || failed_here

echo "fn-typed extern struct-ref smoke OK (stage0/stage1); nullable C callback ABI OK (stage1)"
