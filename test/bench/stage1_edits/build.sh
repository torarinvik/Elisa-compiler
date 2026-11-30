#!/usr/bin/env bash
# Link the Darwin O0 benchmark product in a private directory.
set -eu
source scripts/platform.sh
bash scripts/build_stage1_llvm_bridge.sh "$BENCH_OUTPUT/bridge.o" &
bridge=$!
status=0
"$BENCH_STAGE0" -emit obj -O0 -o "$BENCH_OUTPUT/driver.o" src/driver/elisac.elisa || status=$?
wait "$bridge" || exit 1
[[ "$status" == 0 ]] || exit "$status"

bash scripts/write_profiler_hook_fallbacks.sh > "$BENCH_OUTPUT/hooks.c"
"$ELISA_LLVM_BIN_DIR/clang" -fno-builtin -Wl,-dead_strip -Wl,-stack_size,0x20000000 \
    -Wl,-search_paths_first -o "$ELISA_STAGE1_BIN" "$BENCH_OUTPUT/driver.o" \
    "$BENCH_OUTPUT/bridge.o" "$BENCH_OUTPUT/hooks.c" -L"$ELISA_LLVM_LIBDIR" \
    $ELISA_LLVM_LIBS -lc++ $ELISA_LINK_EXE_FLAGS -Wl,-rpath,"$ELISA_LLVM_LIBDIR"
