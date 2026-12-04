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
  echo "errorset wrapper static-const branch smoke FAIL: $1" >&2
  exit 1
}

FIXTURE="$REPO_ROOT/test/repro/error_handling/wrapper_return_visibility/errorset_wrapper_return_static_const_branch.elisa"
set +e
stage0_output="$("$ELISACORE_BIN" -emit semantic "$FIXTURE" 2>&1)"
stage0_status=$?
set -e
[[ "$stage0_status" == 0 ]] || fail "Stage0 rejected the active root-const provider: $stage0_output"
if grep -qF 'cannot propagate' <<< "$stage0_output"; then
  fail "Stage0 selected a mismatched ErrorSet: $stage0_output"
fi

stage1_output="$("$RPT" < "$FIXTURE")"
grep -q '^P 0$' <<< "$stage1_output" || fail "Stage1 returned a nonzero process status: $stage1_output"
if grep -qE 'cannot propagate|return type expects error\[' <<< "$stage1_output"; then
  fail "Stage1 let the inactive nested const select ProviderB: $stage1_output"
fi

echo "errorset wrapper static-const branch smoke OK"
