#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# An optional that a null test has shown to hold a value is that value where one is expected: in
# a declaration, an argument, a result, an operand, a local without a type. So is a field, and an
# optional whose copy was tested. Stage1 used to refuse it there.
#
# Without a test both must refuse it, whether a name is declared optional or a call, a field, a
# tuple, a pattern or a loop gives the optional (unproven_sources_refused.elisa).
#
# Where an optional number is expected, a reference to a number is read too; Stage1 used to give an
# empty one.
#
# Both compilers must accept the fixtures whose names end in `_run`, and their programs must return
# 0 at -O0 and at -O2; Stage0 refuses only copies_kept_run.elisa and named_null_tests_run.elisa,
# as it reads no proof from `held is not null`. Both must refuse every function of
# unproven_refused.elisa whose name ends in `_refused`, where nothing shows the optional to hold a
# value of the expected type. Stage1 used to accept one in an assignment and in a field.
#
# Stage1 must also refuse the fixtures whose names start with `changed_`, where the optional may
# have been emptied since the test. Stage0 accepts them, and their programs read through null.
# kept_past_branch_run.elisa has the blocks after which a test still counts, and
# kept_through_loop_run.elisa the loops.
#
# A test in a contract proves a read only while the program runs it, so an optimized build of Stage1
# keeps it: contracts_kept_when_read.elisa must stop there too. Stage0 does not read by a contract.
#
# Conditionals with an optional in a branch are owned_borrowed_branches_smoke.sh.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
REPO_ROOT="$ROOT"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURES="$ROOT/test/parity/fixtures/proven_optionals"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/proven-optional-values.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "proven optional values smoke FAIL: $1" >&2; exit 1; }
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

# PROGRAM, compiled by COMPILER at LEVEL, must return 0.
check_program() {
    local compiler="$1" program="$2" level="$3" status=0
    compile_object "$compiler" "$program" "$level" ||
        fail "$compiler $level refused $program: $(cat "$WORK/$program.$compiler.log")"
    if [[ ! -x "$CLANG" || ! -f "$RUNTIME" ]]; then
        echo "  no runtime object to link: $program was not run"
        return
    fi
    "$CLANG" $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/$program.$compiler.o" "$RUNTIME" || fail "$compiler $level: $program does not link"
    "$WORK/program" || status=$?
    [[ "$status" == 0 ]] || fail "$compiler $level: check $status of $program is wrong"
}

for level in -O0 -O2; do
    for program in read_as_value_run read_as_optional_run read_in_other_forms_run kept_past_branch_run kept_through_loop_run proven_sources_run; do
        check_program stage0 "$program" "$level"
        check_program stage1 "$program" "$level"
    done
    check_program stage1 copies_kept_run "$level"
    check_program stage1 named_null_tests_run "$level"
done

for level in -O0 -O2; do
    program=contracts_kept_when_read
    compile_object stage1 "$program" "$level" || fail "stage1 $level refused $program: $(cat "$WORK/$program.stage1.log")"
    [[ -x "$CLANG" && -f "$RUNTIME" ]] || continue
    "$CLANG" $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/$program.stage1.o" "$RUNTIME" || fail "stage1 $level: $program does not link"
    "$WORK/program" || fail "stage1 $level: $program stops although it keeps its contracts"
    arguments=()
    for function in $(grep -o '^def \(required\|asserted\)[a-z_]*' "$FIXTURES/$program.elisa" | cut -d' ' -f2); do
        arguments+=("$function")
        status=0
        ("$WORK/program" "${arguments[@]}") >/dev/null 2>&1 || status=$?
        [[ "$status" == 134 ]] || fail "stage1 $level: $function ends with $status and not at its broken contract"
    done
done

# The functions of FIXTURE that the checker named in LOG, in source order.
refused_functions() {
    local fixture="$1" log="$2"
    { grep -v 'warning:' "$log" || true; } | { grep -oE "$fixture\.elisa:[0-9]*:.*(expects|cannot assign|field access requires)" || true; } | cut -d: -f2 |
        awk 'NR == FNR { refused[$1] = 1; next }
             /^def / { name = $2; sub(/\(.*/, "", name) }
             FNR in refused && !(name in shown) { shown[name] = 1; print name }' - "$FIXTURES/$fixture.elisa"
}

# COMPILER must refuse each function of FIXTURE whose name ends in `_refused`, and no other.
check_refused() {
    local compiler="$1" fixture="$2" log="$WORK/$2.$1.log"
    grep -o '^def [a-z_]*_refused' "$FIXTURES/$fixture.elisa" | cut -d' ' -f2 >"$WORK/expected"
    compile_object "$compiler" "$fixture" && fail "$compiler accepted an optional of $fixture that may be empty"
    refused_functions "$fixture" "$log" >"$WORK/refused"
    diff "$WORK/expected" "$WORK/refused" >&2 || fail "$compiler does not refuse each function of $fixture: $(cat "$log")"
}

check_refused stage0 unproven_refused
check_refused stage1 unproven_refused
check_refused stage0 unproven_sources_refused
check_refused stage1 unproven_sources_refused
check_refused stage1 changed_field_refused
check_refused stage1 changed_in_loop_refused
check_refused stage1 changed_reference_refused
check_refused stage1 changed_value_refused
check_refused stage1 named_null_tests_refused
check_refused stage1 changed_before_branch_refused
check_refused stage1 changed_in_branch_refused

# The checker leaves these to the backend, which declines each function but `main`.
fixture=changed_in_value_loop_refused
log="$WORK/$fixture.stage1.log"
compile_object stage1 "$fixture" && fail "stage1 accepted an optional of $fixture that may be empty"
for function in $(grep -o '^def [a-z_]*' "$FIXTURES/$fixture.elisa" | cut -d' ' -f2 | grep -vx main); do
    grep -q "declined .*$function@" "$log" || fail "stage1 did not decline $function: $(cat "$log")"
done

refused_count="$(cat "$FIXTURES"/*_refused.elisa | grep '^def ' | grep -c '_refused(')"
echo "proven optional values smoke OK: proven optionals read as values, $refused_count unproven ones refused"
