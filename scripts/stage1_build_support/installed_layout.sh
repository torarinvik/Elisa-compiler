#!/usr/bin/env bash
# Give a self-hosted compiler generation the layout of an installed compiler.
#
# A Stage1 compiler trusts exactly one standard library: the `elisacore_std` folder that
# sits beside the `bin` folder holding the running executable (ROOT/bin/elisac and
# ROOT/elisacore_std/). Only functions from that library count as the compiler's own
# runtime, for example the task group functions behind `nursery` and `par` blocks.
#
# A generation linked straight into a build folder has no `bin` folder above it, so it
# trusts no standard library and declines every structured-concurrency block. This helper
# links the product to GENERATION_DIRECTORY/bin/NAME, points
# GENERATION_DIRECTORY/elisacore_std at this checkout's library, and keeps the familiar
# GENERATION_DIRECTORY/NAME path as a symbolic link to the real product.
#
#   source scripts/stage1_build_support/installed_layout.sh
#   product="$(stage1_installed_product_path "$OUT_DIR" elisac-stage1-gen2)"
#   clang ... -o "$product" ...
#   stage1_publish_installed_product "$OUT_DIR" elisac-stage1-gen2

# Prepare GENERATION_DIRECTORY and print the path the product must be linked to.
stage1_installed_product_path() {
  local generation_directory="$1" product_name="$2"
  local checkout_root
  checkout_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
  mkdir -p "$generation_directory/bin"
  ln -sfn "$checkout_root/elisacore_std" "$generation_directory/elisacore_std"
  printf '%s\n' "$generation_directory/bin/$product_name"
}

# Make GENERATION_DIRECTORY/NAME a symbolic link to the product under bin/.
stage1_publish_installed_product() {
  local generation_directory="$1" product_name="$2"
  ln -sfn "bin/$product_name" "$generation_directory/$product_name"
}
