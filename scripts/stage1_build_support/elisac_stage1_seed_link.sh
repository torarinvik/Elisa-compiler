# Linking the Stage1 product for elisac_stage1_seed.sh, which sources this file and owns the
# variables these functions read.
#
# The bootstrap compiler keeps working after its object is complete: it saves what the next
# build reuses. The product links during that time, from a private snapshot of the object,
# and the seed accepts that link only when the compiler exited successfully and the snapshot
# equals the object it left behind. A compiler that writes its object in place can show a
# partial file; its snapshot then differs, and the seed links again from the finished object.

# Builds the LLVM bridge, then leaves the marker that tells the link beside the compiler
# that the bridge is complete. Stopping this job stops the builder too.
seed_build_llvm_bridge() {
  local builder
  trap 'kill "$builder" 2>/dev/null' TERM
  bash "$ROOT/scripts/build_stage1_llvm_bridge.sh" "$ELISA_SEED_LLVM_BRIDGE" &
  builder=$!
  wait "$builder" && : >"$ELISA_SEED_LLVM_BRIDGE.built"
}

# The processor the product is built for, for its provenance: `native` with its name.
seed_processor_name() {
  local flag=-march name
  [[ "$ELISACORE_TARGET_CPU" == native ]] || { printf '%s\n' "$ELISACORE_TARGET_CPU"; return; }
  [[ "$ELISA_HOST_ARCH" == x86_64 ]] || flag=-mcpu
  name="$("$ELISA_CLANG_TOOL" "$flag=native" -### -x c -c /dev/null 2>&1 | sed -n 's/.*"-target-cpu" "\([^"]*\)".*/\1/p' | head -1)" || name=""
  printf '%s\n' "native${name:+ ($name)}"
}

# Prints what processor $1 must be able to do, in the words of __builtin_cpu_supports.
seed_processor_features() {
  local macros feature
  if [[ "$1" == x86-64-v2 ]]; then
    printf '%s\n' sse3 ssse3 sse4.1 sse4.2 popcnt
    return
  fi
  macros="$("$ELISA_CLANG_TOOL" "-march=$1" -dM -E -x c /dev/null)" || return
  for feature in sse3 ssse3 sse4.1 sse4.2 sse4a popcnt avx avx2 bmi bmi2 lzcnt fma f16c movbe adx avx512f avx512bw avx512cd avx512dq avx512vl amx-tile; do
    if grep -q "^#define __$(printf %s "$feature" | tr 'a-z.-' 'A-Z__')__ " <<<"$macros"; then printf '%s\n' "$feature"; fi
  done
}

# Prints C that ends a product built for processor $1 with a sentence on a machine that lacks
# one of its abilities. Without it the product stops at some instruction, or goes on with a
# wrong number: older processors run `lzcnt` as another instruction. This C is compiled for the
# oldest processor of the architecture and runs before `main`, so it can say so anywhere.
seed_write_processor_check() {
  local processor="$1" features feature
  [[ "$ELISA_HOST_OS-$ELISA_HOST_ARCH" == Linux-x86_64 ]] || return 0
  features="$(seed_processor_features "$processor")" || {
    echo "seed: clang does not know the processor \"$processor\" (ELISACORE_TARGET_CPU)" >&2
    return 2
  }
  cat <<'EOF'
#include <unistd.h>
#define ELISA_NEEDS(FEATURE) \
    if (!__builtin_cpu_supports(FEATURE)) { \
        static const char text[] = "error: this compiler was built for the processor " ELISA_PROCESSOR ", and this machine's has no " FEATURE "; seed it with ELISACORE_TARGET_CPU=x86-64 to run on every x86-64 processor\n"; \
        ssize_t written = write(2, text, sizeof text - 1); \
        (void)written; \
        _exit(2); \
    }
EOF
  printf '#define ELISA_PROCESSOR "%s"\n' "$processor"
  echo '__attribute__((constructor(101))) static void elisa_check_processor(void) {'
  echo '    __builtin_cpu_init();'
  for feature in $features; do printf '    ELISA_NEEDS("%s")\n' "$feature"; done
  echo '}'
}

# Links object $1, the bootstrap runtime where one was requested, the LLVM bridge and the
# profiler-hook fallbacks into the staged product.
seed_link_product() {
  "$ELISA_CLANG_TOOL" -fno-builtin "${seed_link_flags[@]}" -o "$seed_output" "$1" "${seed_link_extra_objects[@]}" "$seed_profile_hook_source" -L"$seed_llvm_libdir" $ELISA_LLVM_LIBS "$seed_cxx_lib" $ELISA_LINK_EXE_FLAGS "${seed_rpath[@]+${seed_rpath[@]}}"
}

# Runs beside the bootstrap compiler: snapshots its object as soon as that exists, then
# links the snapshot once the LLVM bridge is built. The linker's messages are kept for the
# seed to replay if it accepts the link.
seed_link_when_object_lands() {
  "$ELISA_TOOL_PYTHON" "$ROOT/scripts/stage1_build_support/wait_for_files.py" "$ELISA_SEED_STAGE_DIR" "$seed_object" || return 1
  elisa_snapshot_file "$seed_object" "$seed_object_snapshot" || return 1
  "$ELISA_TOOL_PYTHON" "$ROOT/scripts/stage1_build_support/wait_for_files.py" "$ELISA_SEED_STAGE_DIR" "$ELISA_SEED_LLVM_BRIDGE.built" || return 1
  seed_link_product "$seed_object_snapshot" 2>"$seed_early_link_messages"
}

# Leaves the linked product at seed_output: the link made beside the compiler when its
# snapshot equals the finished object, a new link of the finished object otherwise.
seed_finish_product_link() {
  local early_link_status=0
  wait "$ELISA_SEED_EARLY_LINK_PID" || early_link_status=$?
  ELISA_SEED_EARLY_LINK_PID=""
  if [[ "$early_link_status" -eq 0 ]] && cmp -s "$seed_object_snapshot" "$seed_object"; then
    cat "$seed_early_link_messages" >&2
  else
    rm -f "$seed_output"
    seed_link_product "$seed_object"
  fi
  rm -f "$seed_object_snapshot" "$ELISA_SEED_LLVM_BRIDGE" "$ELISA_SEED_LLVM_BRIDGE.built"
}
