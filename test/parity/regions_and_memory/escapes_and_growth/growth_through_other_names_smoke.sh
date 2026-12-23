#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# An array of the caller that a function fills through a second name grows in the caller's region.
# The second name may be a copy with or without a type, a copy of an optional reference, what `get`,
# `is` or a loop finds in one, or a name inside a block that gives a value; and of two optional
# parameters each grows in its own region. Stage1 used to grow these in the function's own region,
# so that the caller read freed memory, or refused them.
#
# Both compilers must compile named_again.elisa to a program that returns 0 at -O0 and at -O2, and
# Stage1 named_in_a_match.elisa as well.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
REPO_ROOT="$ROOT"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
FIXTURES="$ROOT/test/repro/borrow_and_escape_suites/growth_through_other_names"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/growth-through-other-names.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "growth through other names smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"
[[ -x "$CLANG" && -f "$RUNTIME" ]] || fail "no clang or no runtime object to link with"

# PROGRAM, compiled by the COMMAND called NAME at LEVEL, must return 0.
check_program() {
    local name="$1" program="$2" level="$3" status=0
    shift 3
    "$@" -emit obj "$level" -o "$WORK/program.o" "$FIXTURES/$program.elisa" > "$WORK/log" 2>&1 ||
        fail "$name $level refused $program: $(grep -v warning "$WORK/log" | head -3)"
    "$CLANG" $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/program.o" "$RUNTIME" || fail "$name $level: $program does not link"
    "$WORK/program" || status=$?
    [[ "$status" == 0 ]] || fail "$name $level: array $status of $program is wrong"
}

for level in -O0 -O2; do
    check_program stage0 named_again "$level" "$ELISACORE_BIN"
    check_program stage1 named_again "$level" "$ROOT/scripts/elisac_stage1.sh"
    check_program stage1 named_in_a_match "$level" "$ROOT/scripts/elisac_stage1.sh"
done
echo "growth through other names smoke OK: 23 forms at -O0 and -O2"
