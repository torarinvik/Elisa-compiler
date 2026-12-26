#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `try` inside a larger expression. Both compilers must compile each program to one that returns 0
# at -O0 and at -O2.
#
# get_of_try: `get (try f()) else ...` passes an error of `f` on and recovers from an absent value.
# Stage1 used to recover from the error and go on without a value where the result was discarded
# (`_ = ...`), and to pass over the error or refuse the function where a value follows `else`.
#
# try_arguments: Stage1 used to refuse two `try` arguments of one call, to evaluate a single one
# before the arguments in front of it, and to unwrap an outcome that was passed on without `try`.
#
# match_of_try: Stage1 used to read the statement `match try f():` as `catch f():`, so that its first
# arm ran for every value, and to call `f` again for each struct pattern after the first.
# outcomes_of_function_values: Stage1 used to refuse `catch` and `try ... else` on a call through a
# function value.
#
# fallible_call_beside_module: Stage1 used to miss that `Cells::woken` is fallible where the caller
# stands in another module inside the same one, and to read the status of the call as its value.
#
# try_fills_optional_place: Stage1 used to refuse `place <- try f()` where the place is optional.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
REPO_ROOT="$ROOT"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
FIXTURES="$ROOT/test/repro/error_handling/try_expressions"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/try-in-expressions.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "try in expressions smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"
[[ -x "$CLANG" && -f "$RUNTIME" ]] || fail "no clang or no runtime object to link with"

for program in get_of_try try_arguments match_of_try outcomes_of_function_values \
    fallible_call_beside_module try_fills_optional_place; do
    for level in -O0 -O2; do
        for compiler in "$ELISACORE_BIN" "$ROOT/scripts/elisac_stage1.sh"; do
            "$compiler" -emit obj "$level" -o "$WORK/program.o" "$FIXTURES/$program.elisa" > "$WORK/log" 2>&1 ||
                fail "$compiler $level refused $program: $(grep -v warning "$WORK/log" | head -3)"
            "$CLANG" $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/program.o" "$RUNTIME" ||
                fail "$compiler $level: $program does not link"
            status=0
            "$WORK/program" || status=$?
            [[ "$status" == 0 ]] || fail "$compiler $level: form $status of $program goes another way"
        done
    done
done
echo "try in expressions smoke OK: every program returns 0 at -O0 and -O2"
