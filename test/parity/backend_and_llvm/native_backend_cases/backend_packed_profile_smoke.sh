#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN" || exit $?
LLVM_CONFIG="${LLVM_CONFIG:-$ELISA_LLVM_BIN_DIR/llvm-config}"
[ -x "$ELISACORE_BIN" ] || { echo "backend packed profile smoke FAIL: no elisac" >&2; exit 1; }
[ -x "$LLVM_CONFIG" ] || { echo "backend packed profile smoke FAIL: no llvm-config" >&2; exit 1; }

BUILD="$ROOT/build/packed_profile_smoke"
mkdir -p "$BUILD"
LIBDIR="$($LLVM_CONFIG --libdir)"
RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
[ -f "$RUNTIME_OBJ" ] || { echo "backend packed profile smoke FAIL: no runtime object" >&2; exit 1; }

"$ELISACORE_BIN" -emit obj -O2 -o "$BUILD/driver.o" "$ROOT/test/breadth/emit_native.elisa" >/dev/null 2>&1
# The OPTIONAL hooks a real link resolves to the compiler's weak fallbacks.
# Without them this link fails outright on _elisa_profile_* (the arena calls
# the profiler ABI unconditionally), which is what kept this gate red.
source "$ROOT/test/parity/shared/native_optional_hook_objects.sh"
elisa_native_optional_hook_objects "$BUILD" "$ROOT"
bash "$ROOT/scripts/build_stage1_llvm_bridge.sh" "$BUILD/llvm_bridge.o"
CXX_RUNTIME=-lc++
[[ "$(uname -s)" == Linux ]] && CXX_RUNTIME=-lstdc++
clang -o "$BUILD/driver" "$BUILD/driver.o" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}" "$BUILD/llvm_bridge.o" -L"$LIBDIR" $ELISA_LLVM_LIBS "$CXX_RUNTIME" $ELISA_LINK_EXE_FLAGS -Wl,-rpath,"$LIBDIR"

src=$'@packed_profile(retained_reads)\npacked enum Node:\n    Leaf(v: i64)\n    Tag(t: i64)\n\ndef build(owner: Arena) -> i64:\n    store: Node.Store[Local] = Node.Store(owner)\n    result: mutable i64 = 0\n    in store:\n        n: Node = new Node.Leaf(v: 42)\n        result <- match n:\n            Node.Leaf(v): v\n            Node.Tag(t): t\n    return result\n\ndef main() -> i64:\n    region r(4096):\n        return build(r)\n'
printf '%s' "$src" | "$BUILD/driver" > "$BUILD/profile.ll"
grep -q 'declare ptr @ctx_packed_store_state_new(ptr, i64)' "$BUILD/profile.ll"
grep -q 'declare.*@ctx_packed_store_alloc_fixed_tagged_index_result' "$BUILD/profile.ll"
grep -q 'call i64 @ctx_packed_store_read_index_word(ptr .* i32 .* i64 1)' "$BUILD/profile.ll"
"${LLC:-$ELISA_LLVM_BIN_DIR/llc}" -filetype=obj -o "$BUILD/profile.o" "$BUILD/profile.ll"
RUNTIME_LINK_INPUTS=("$BUILD/profile.o" "$RUNTIME_OBJ")
# The native callback and varargs hooks are intentionally unresolved in the shared
# runtime. This standalone executable has no embedding host, so provide the same
# no-op fallback used by the Stage1 wrapper's executable link path.
if nm -u "$RUNTIME_OBJ" 2>/dev/null | grep -Eq 'elisa_native_callback_|va_copy|va_end'; then
    FALLBACK_OBJ="$BUILD/native_callback_fallback.o"
    clang -c -fPIC -fno-builtin -O2 -o "$FALLBACK_OBJ" "$ROOT/scripts/pymodule_runtime_fallback.c"
    RUNTIME_LINK_INPUTS+=("$FALLBACK_OBJ")
fi
clang -o "$BUILD/profile" "${RUNTIME_LINK_INPUTS[@]}"
set +e
"$BUILD/profile"
status=$?
set -e
test "$status" -eq 42
echo "backend packed profile smoke OK"
