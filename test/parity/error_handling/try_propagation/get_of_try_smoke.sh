#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `get (try f()) else ...` passes an error of `f` on and recovers from an absent value. Stage1 used
# to recover from the error and go on without a value where the result was discarded (`_ = ...`),
# and to pass over the error or refuse the function where a value follows `else`.
#
# Both compilers must compile get_of_try.elisa to a program that returns 0 at -O0 and at -O2.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
REPO_ROOT="$ROOT"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
SOURCE="$ROOT/test/repro/error_handling/try_expressions/get_of_try.elisa"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/get-of-try.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "get of try smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"
[[ -x "$CLANG" && -f "$RUNTIME" ]] || fail "no clang or no runtime object to link with"

for level in -O0 -O2; do
    for compiler in "$ELISACORE_BIN" "$ROOT/scripts/elisac_stage1.sh"; do
        "$compiler" -emit obj "$level" -o "$WORK/program.o" "$SOURCE" > "$WORK/log" 2>&1 ||
            fail "$compiler $level refused it: $(grep -v warning "$WORK/log" | head -3)"
        "$CLANG" -o "$WORK/program" "$WORK/program.o" "$RUNTIME" || fail "$compiler $level: it does not link"
        status=0
        "$WORK/program" || status=$?
        [[ "$status" == 0 ]] || fail "$compiler $level: form $status goes another way"
    done
done
echo "get of try smoke OK: 13 forms at -O0 and -O2"
