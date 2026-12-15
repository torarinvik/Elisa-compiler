#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# An optional that a null test has shown to hold a value is that value where one is expected: in
# a declaration, an argument, a result. Stage1 used to refuse it there.
#
# Both compilers must accept read_as_value_run.elisa, and its program must return 0 at -O0 and at
# -O2. Both must refuse every function of unproven_refused.elisa whose name ends in `_refused`,
# where nothing shows the optional to hold a value of the expected type.
#
# Stage1 must also refuse changed_in_loop_refused.elisa and changed_in_value_loop_refused.elisa.
# Stage0 accepts them, and their programs read through null.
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

read_as_value=read_as_value_run
for compiler in stage0 stage1; do
    for level in -O0 -O2; do
        compile_object "$compiler" "$read_as_value" "$level" ||
            fail "$compiler $level refused $read_as_value: $(cat "$WORK/$read_as_value.$compiler.log")"
        if [[ ! -x "$CLANG" || ! -f "$RUNTIME" ]]; then
            echo "  no runtime object to link: $read_as_value was not run"
            continue
        fi
        "$CLANG" -o "$WORK/program" "$WORK/$read_as_value.$compiler.o" "$RUNTIME" || fail "$compiler $level: $read_as_value does not link"
        status=0
        "$WORK/program" || status=$?
        [[ "$status" == 0 ]] || fail "$compiler $level: check $status of $read_as_value is wrong"
    done
done

# The functions of unproven_refused.elisa that the checker named in LOG, in source order.
refused_functions() {
    local log="$1"
    { grep -v 'warning:' "$log" || true; } | { grep -o 'unproven_refused\.elisa:[0-9]*:.*expects' || true; } | cut -d: -f2 |
        awk 'NR == FNR { refused[$1] = 1; next }
             /^def / { name = $2; sub(/\(.*/, "", name) }
             FNR in refused && !(name in shown) { shown[name] = 1; print name }' - "$FIXTURES/unproven_refused.elisa"
}

unproven=unproven_refused
grep -o '^def [a-z_]*_refused' "$FIXTURES/$unproven.elisa" | cut -d' ' -f2 >"$WORK/expected"
for compiler in stage0 stage1; do
    compile_object "$compiler" "$unproven" && fail "$compiler accepted an optional that may be empty"
    refused_functions "$WORK/$unproven.$compiler.log" >"$WORK/refused"
    diff "$WORK/expected" "$WORK/refused" >&2 || fail "$compiler does not refuse each function: $(cat "$WORK/$unproven.$compiler.log")"
done

compile_object stage1 changed_in_loop_refused && fail "stage1 accepted an optional that the loop empties"
grep -q 'variable "size" expects i64, got optional' "$WORK/changed_in_loop_refused.stage1.log" ||
    fail "stage1 refused the loop for another reason: $(cat "$WORK/changed_in_loop_refused.stage1.log")"

value_loop=changed_in_value_loop_refused
compile_object stage1 "$value_loop" && fail "stage1 accepted an optional that a loop value empties"
for function in in_a_loop_value changed_by_an_inner_loop; do
    grep -q "declined .*$function@" "$WORK/$value_loop.stage1.log" || fail "stage1 did not decline $function: $(cat "$WORK/$value_loop.stage1.log")"
done

echo "proven optional values smoke OK: proven optionals read as values, $(wc -l <"$WORK/expected" | tr -d ' ') unproven ones refused"
