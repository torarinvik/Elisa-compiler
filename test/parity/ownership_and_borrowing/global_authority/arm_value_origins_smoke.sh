#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A local with no declared type may be bound from a `match` or `catch` whose arms bind names and
# yield something else: `chosen = match key: null: 3 / held: held + 1`. Stage1 used to call such
# an arm an unknown reference and asked for a `can Global.Read` where `chosen` was read.
#
# Both compilers must accept arm_values_run.elisa; arm_statements_run.elisa, whose arms run
# statements first; arm_endings_run.elisa, whose arms end in an `if`, a `match` or a `catch`; and
# arm_tuples_run.elisa, whose arms yield tuples. Each program returns 0 at -O0 and at -O2.
# They must refuse arm_values_refused.elisa, whose arms read or borrow a mutable global, at the
# same arms. In arm_alias_read_refused.elisa the borrow is granted and Stage1 must still refuse
# each later access through the local.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
REPO_ROOT="$ROOT"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
STAGE1_BIN="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURES="$ROOT/test/parity/fixtures/global_authority"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/arm-value-origins.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "arm value origins smoke FAIL: $1" >&2; exit 1; }
[[ -x "$STAGE1_BIN" ]] || fail "stage1 unavailable"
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

# The places at which COMPILER refused an access in FIXTURE, as `line:column`.
refused_accesses() {
    sed -n "s/.*$2\.elisa:\([0-9]*:[0-9]*\)-.*mutable global [a-z]* requires can\[Global\].*/\1/p" "$WORK/$2.$1.log" | sort -u
}

for run in arm_values_run arm_statements_run arm_endings_run arm_tuples_run returned_records_run; do
    for compiler in stage0 stage1; do
        for level in -O0 -O2; do
            compile_object "$compiler" "$run" "$level" || fail "$compiler $level refused $run: $(cat "$WORK/$run.$compiler.log")"
            if [[ ! -x "$CLANG" || ! -f "$RUNTIME" ]]; then
                echo "  no runtime object to link: $run was not run"
                continue
            fi
            "$CLANG" $ELISA_LINK_EXE_FLAGS -o "$WORK/$run.$compiler" "$WORK/$run.$compiler.o" "$RUNTIME" || fail "$compiler $level: $run does not link"
            status=0
            "$WORK/$run.$compiler" || status=$?
            [[ "$status" == 0 ]] || fail "$compiler $level: $run returned $status, not 0"
        done
    done
done

refused=arm_values_refused
for compiler in stage0 stage1; do
    compile_object "$compiler" "$refused" && fail "$compiler accepted arms that reach a mutable global"
    refused_accesses "$compiler" "$refused" >"$WORK/$compiler.places"
    while read -r arm; do
        grep -Fxq "$arm" "$WORK/$compiler.places" || fail "$compiler did not refuse the arm at $arm: $(cat "$WORK/$refused.$compiler.log")"
    done < <(awk '/# refused$/ { match($0, /&?(counter|pair)/); start = RSTART + (substr($0, RSTART, 1) == "&"); print NR ":" start }' "$FIXTURES/$refused.elisa")
done

for compiler in stage0 stage1; do
    refused=returned_records_refused
    compile_object "$compiler" "$refused" && fail "$compiler dropped the producer's global read"
    grep -Fq 'requires can[Global]' "$WORK/$refused.$compiler.log" ||
        fail "$compiler refused the producer for another reason: $(cat "$WORK/$refused.$compiler.log")"
done

alias=arm_alias_read_refused
compile_object stage1 "$alias" && fail "stage1 lost track of a global that an arm borrows"
refused_accesses stage1 "$alias" >"$WORK/alias.places"
while read -r use; do
    grep -Fxq "$use:5" "$WORK/alias.places" || fail "stage1 did not refuse the access on line $use: $(cat "$WORK/$alias.stage1.log")"
done < <(grep -n 'chosen\[0\]' "$FIXTURES/$alias.elisa" | cut -d: -f1)

echo "arm value origins smoke OK"
