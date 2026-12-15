#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# An optional that a null test has shown to hold a value is that value where one is expected: in
# a declaration, an argument, a result, an operand, a local without a type. So is a field, and an
# optional whose copy was tested. Stage1 used to refuse it there.
#
# Both compilers must accept the two `_run.elisa` fixtures, and their programs must return 0 at -O0
# and at -O2. Both must refuse every function of unproven_refused.elisa whose name ends in
# `_refused`, where nothing shows the optional to hold a value of the expected type.
#
# Stage1 must also refuse every such function of changed_field_refused.elisa, and
# changed_before_branch_refused.elisa, whose reads are in a branch of a conditional, and
# changed_in_loop_refused.elisa and changed_in_value_loop_refused.elisa. Stage0 accepts them, and
# their programs read through null.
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

for program in read_as_value_run read_in_other_forms_run; do
    for compiler in stage0 stage1; do
        for level in -O0 -O2; do
            compile_object "$compiler" "$program" "$level" ||
                fail "$compiler $level refused $program: $(cat "$WORK/$program.$compiler.log")"
            if [[ ! -x "$CLANG" || ! -f "$RUNTIME" ]]; then
                echo "  no runtime object to link: $program was not run"
                continue
            fi
            "$CLANG" -o "$WORK/program" "$WORK/$program.$compiler.o" "$RUNTIME" || fail "$compiler $level: $program does not link"
            status=0
            "$WORK/program" || status=$?
            [[ "$status" == 0 ]] || fail "$compiler $level: check $status of $program is wrong"
        done
    done
done

# The functions of FIXTURE that the checker named in LOG, in source order.
refused_functions() {
    local fixture="$1" log="$2"
    { grep -v 'warning:' "$log" || true; } | { grep -o "$fixture\.elisa:[0-9]*:.*expects" || true; } | cut -d: -f2 |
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
check_refused stage1 changed_field_refused

compile_object stage1 changed_in_loop_refused && fail "stage1 accepted an optional that the loop empties"
grep -q 'variable "size" expects i64, got optional' "$WORK/changed_in_loop_refused.stage1.log" ||
    fail "stage1 refused the loop for another reason: $(cat "$WORK/changed_in_loop_refused.stage1.log")"

value_loop=changed_in_value_loop_refused
compile_object stage1 "$value_loop" && fail "stage1 accepted an optional that a loop value empties"
for function in in_a_loop_value changed_by_an_inner_loop; do
    grep -q "declined .*$function@" "$WORK/$value_loop.stage1.log" || fail "stage1 did not decline $function: $(cat "$WORK/$value_loop.stage1.log")"
done

before_branch=changed_before_branch_refused
compile_object stage1 "$before_branch" && fail "stage1 accepted an optional in a branch that a block before it empties"
for function in $(grep -o '^def [a-z_]*_refused' "$FIXTURES/$before_branch.elisa" | cut -d' ' -f2); do
    grep -q "declined .*$function@" "$WORK/$before_branch.stage1.log" || fail "stage1 did not decline $function: $(cat "$WORK/$before_branch.stage1.log")"
done

refused_count="$(cat "$FIXTURES/unproven_refused.elisa" "$FIXTURES/changed_field_refused.elisa" "$FIXTURES/changed_before_branch_refused.elisa" | grep -c '^def [a-z_]*_refused')"
echo "proven optional values smoke OK: proven optionals read as values, $refused_count unproven ones refused"
