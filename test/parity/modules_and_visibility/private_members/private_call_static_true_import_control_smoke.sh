#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
STAGE1="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}"
bash "$REPO_ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN"
bash "$REPO_ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

fail() {
    echo "private call static-true import visibility smoke FAIL: $1" >&2
    exit 1
}

FIXTURE="$REPO_ROOT/test/repro/modules_and_visibility/private_visibility/private_call_static_true_import_control.elisa"
set +e
stage0_output="$("$ELISACORE_BIN" -emit semantic "$FIXTURE" 2>&1)"
stage0_rc=$?
set -e
[[ "$stage0_rc" == 0 ]] || fail "Stage0 rejected the active public import: $stage0_output"
if grep -qF 'is private to module' <<< "$stage0_output"; then
    fail "Stage0 reported the inactive private import: $stage0_output"
fi

stage1_output="$("$RPT" < "$FIXTURE")"
grep -q '^P 0$' <<< "$stage1_output" || fail "Stage1 returned a nonzero process status: $stage1_output"
if grep -qF 'is private to module' <<< "$stage1_output"; then
    fail "Stage1 reported the inactive private import: $stage1_output"
fi

# The conditions `'A' == 65` and `Flags::ENABLED` fold for the backend, so the global
# authority pass must select the same import arms rather than treat every function as
# touching globals. Both compilers build the program and compute the same answer.
. "$REPO_ROOT/scripts/platform.sh"
RUNTIME="${ELISA_RUNTIME_OBJ:-$REPO_ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-private-call-static.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
"$ELISACORE_BIN" -emit obj -o "$WORK/stage0.o" "$FIXTURE" >/dev/null || fail "Stage0 did not build the fixture"
ELISA_STAGE1_BIN="$STAGE1" bash "$REPO_ROOT/scripts/elisac_stage1.sh" -o "$WORK/stage1.o" "$FIXTURE" > "$WORK/stage1.log" 2>&1 \
    || fail "Stage1 did not build the fixture: $(cat "$WORK/stage1.log")"
for compiler in stage0 stage1; do
    clang $ELISA_LD_ALLOW_UNDEFINED $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/$compiler" "$WORK/$compiler.o" "$RUNTIME"
done
set +e
"$WORK/stage0"
stage0_answer=$?
"$WORK/stage1"
stage1_answer=$?
set -e
[[ "$stage0_answer" == 12 ]] || fail "Stage0's program returned $stage0_answer, expected 12"
[[ "$stage1_answer" == "$stage0_answer" ]] || fail "Stage1's program returned $stage1_answer, Stage0's $stage0_answer"

echo "private call static-true import visibility smoke OK"
