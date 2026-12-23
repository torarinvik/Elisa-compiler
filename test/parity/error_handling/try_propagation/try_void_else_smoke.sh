#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Stage1 regression: a void error call with the explicit no-op recovery.
#
# `try f() else void` is a valid statement when f returns void error[E]. It still
# uses the split error ABI (out-slot plus status), but it intentionally swallows
# the status instead of propagating it. Previously stage1 crashed while emitting
# the refinement-shaped expression, whereas stage0 accepted it.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
SOURCE="$ROOT/test/repro/error_handling/try_expressions/try_void_else_void.elisa"
PATHS_SOURCE="$ROOT/test/repro/error_handling/try_expressions/try_void_recovery_paths.elisa"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-try-void.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

[[ -x "$STAGE0" ]] || { echo "void try smoke FAIL: stage0 unavailable" >&2; exit 1; }
[[ -x "$STAGE1" ]] || { echo "void try smoke FAIL: stage1 unavailable" >&2; exit 1; }

[[ -x "$CLANG" ]] || { echo "void try smoke FAIL: clang unavailable" >&2; exit 1; }
for optimization in 0 1 2 3; do
    for generation in stage0 stage1; do
        compiler="$STAGE0"
        [[ "$generation" != stage1 ]] || compiler="$STAGE1"
        output="$WORK/$generation-O$optimization.ll"
        "$compiler" -emit llvm "-O$optimization" -o "$output" "$SOURCE"
        must_fail rg -q '!elisa\.declined|alloca void|load void|store void' "$output"
        paths_output="$WORK/$generation-paths-O$optimization.ll"
        "$compiler" -emit llvm "-O$optimization" -o "$paths_output" "$PATHS_SOURCE"
        must_fail rg -q '!elisa\.declined|alloca void|load void|store void' "$paths_output"
        executable="$WORK/$generation-paths-O$optimization"
        "$CLANG" -Wno-override-module "$paths_output" -o "$executable"
        "$executable"
    done
done

echo "void try else smoke OK: O0-O3 no-op and conditional side-effect recovery match stage0"
