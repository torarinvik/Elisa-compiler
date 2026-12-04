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
