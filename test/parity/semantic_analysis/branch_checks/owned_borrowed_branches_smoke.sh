#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A conditional with a value in one branch and a reference in the other, such as a `darray[T]`
# beside a `darray[T]&`, has no type that holds both. Stage1 used to accept it and store the
# whole array where a pointer belongs, so the program crashed or added up the wrong numbers.
#
# Both compilers must refuse each pair in owned_beside_borrowed_refused.elisa at the same
# place and in the same words. They must accept agreeing_branches_run.elisa, whose branches
# agree or are a number and a reference to one where the number is expected, and its program
# must return 28 on both. Neither the frontend nor the standard library has such a pair.
#
# An optional may stand beside a value. The conditional is then an optional
# (value_beside_optional_run.elisa), or, where a null test has shown the optional to hold a
# value, that value (proven_optional_run.elisa, narrowed_reference_run.elisa). Neither compiler
# may make a program of an optional that nothing shows to hold one (unproven_optional_refused.elisa).
#
# Each program runs at -O0 and at -O2.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
REPO_ROOT="$ROOT"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURES="$ROOT/test/parity/fixtures/branch_values"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/owned-borrowed-branches.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "owned and borrowed branches smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

# Compile FIXTURE to an object with COMPILER (stage0 or stage1) at LEVEL, writing its diagnostics
# to a log.
compile_object() {
    local compiler="$1" fixture="$2" level="${3:--O0}"
    local object="$WORK/$fixture.$compiler.o" log="$WORK/$fixture.$compiler.log" source="$FIXTURES/$fixture.elisa"
    if [[ "$compiler" == stage0 ]]; then
        ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit obj "$level" -o "$object" "$source" >"$log" 2>&1
    else
        "$STAGE1" -emit obj "$level" -o "$object" "$source" >"$log" 2>&1
    fi
}

refused=owned_beside_borrowed_refused
for compiler in stage0 stage1; do
    compile_object "$compiler" "$refused" && fail "$compiler accepted a value beside a reference"
    grep -v 'warning:' "$WORK/$refused.$compiler.log" | grep -o "$refused\.elisa:.*" | LC_ALL=C sort >"$WORK/$compiler.errors" || true
done
pairs="$(grep -c 'are incompatible' "$WORK/stage0.errors" || true)"
[[ "$pairs" == 22 ]] || fail "stage0 refuses $pairs pairs, not 22: $(cat "$WORK/stage0.errors")"
diff "$WORK/stage0.errors" "$WORK/stage1.errors" >&2 || fail "stage1 does not refuse the pairs as stage0 does"

# Both compilers must accept FIXTURE, and its program must return EXPECTED, when a runtime object
# is there to link it with.
expect_return() {
    local fixture="$1" expected="$2" compiler level status
    for compiler in stage0 stage1; do
        for level in -O0 -O2; do
            compile_object "$compiler" "$fixture" "$level" || fail "$compiler $level refused $fixture: $(cat "$WORK/$fixture.$compiler.log")"
            if [[ ! -x "$CLANG" || ! -f "$RUNTIME" ]]; then
                echo "  no runtime object to link: $fixture was not run"
                continue
            fi
            "$CLANG" -o "$WORK/$fixture.$compiler" "$WORK/$fixture.$compiler.o" "$RUNTIME" || fail "$compiler $level: $fixture does not link"
            status=0
            "$WORK/$fixture.$compiler" || status=$?
            [[ "$status" == "$expected" ]] || fail "$compiler $level: $fixture returned $status, not $expected"
        done
    done
}

expect_return agreeing_branches_run 28
expect_return narrowed_reference_run 9
expect_return value_beside_optional_run 0
expect_return proven_optional_run 0

# Stage1's backend declines each function; its checker does not name these yet.
unproven=unproven_optional_refused
compile_object stage0 "$unproven" && fail "stage0 read an optional that may be empty"
compile_object stage1 "$unproven" && fail "stage1 read an optional that may be empty"
for function in never_tested tested_elsewhere given_another_value; do
    grep -q "declined 3:.*$function@" "$WORK/$unproven.stage1.log" || fail "stage1 did not decline $function: $(cat "$WORK/$unproven.stage1.log")"
done

source "$ROOT/test/parity/shared/build_parse_report.sh"
source "$ROOT/test/parity/shared/source_reports.sh"
false_positives="$(source_report_count 'arms are incompatible|branches are incompatible')"
[[ "$false_positives" == 0 ]] || fail "$false_positives pairs reported across the frontend and the standard library"

echo "owned and borrowed branches smoke OK: $pairs pairs refused as stage0 refuses them, agreeing branches run"
