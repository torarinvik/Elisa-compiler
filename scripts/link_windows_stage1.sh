#!/usr/bin/env bash
# Link a Stage1 compiler on Windows from objects another Stage1 compiled for Windows, then
# build the runtime object programs link against. Run it in an MSYS2 CLANGARM64 or CLANG64
# shell from the repository root:
#
#   scripts/link_windows_stage1.sh elisac-stage1-windows.o runtime-windows.o
#
# The first object is src/driver/elisac.elisa and the second elisacore_std/elisacore_runtime.elisa,
# each compiled with `-target-triple <arch>-w64-windows-gnu -emit obj`; see
# docs/development/windows.md.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/platform.sh"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ $# -eq 2 ]] || { echo "usage: $0 compiler.o runtime.o" >&2; exit 2; }
[[ "$ELISA_HOST_OS" == Windows ]] || { echo "$0: run this on Windows, in an MSYS2 CLANG shell" >&2; exit 2; }
compiler_object="$1"
runtime_object="$2"
elisa_export_host_predicates

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
bash "$ROOT/scripts/build_stage1_llvm_bridge.sh" "$work/bridge.o"
bash "$ROOT/scripts/write_profiler_hook_fallbacks.sh" --host-callbacks > "$work/hooks.c"

mkdir -p "$ROOT/bin" "$ROOT/build/runtime"
# The compiler recurses deeply on large sources; its main thread gets the same stack as a seed.
clang -fno-builtin -DELISA_STRONG_RUNTIME_HOOKS $ELISA_LD_DEAD_STRIP $ELISA_LD_STACK_512M \
  -o "$ROOT/bin/elisac-stage1.exe" \
  "$compiler_object" "$runtime_object" "$work/bridge.o" "$work/hooks.c" \
  -L"$("$ELISA_LLVM_BIN_DIR/llvm-config" --libdir)" $ELISA_LLVM_LIBS -lc++
echo "wrote $ROOT/bin/elisac-stage1.exe"
bash "$ROOT/scripts/build_runtime_object.sh" "$ROOT/build/runtime/elisacore_runtime.o"
