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
    echo "try static-alias family smoke FAIL: $1" >&2
    exit 1
}

FIXTURE="$REPO_ROOT/test/repro/error_handling/try_overloads/try_overload_static_alias_family.elisa"
set +e
stage0_output="$("$ELISACORE_BIN" -emit semantic "$FIXTURE" 2>&1)"
stage0_rc=$?
set -e
[[ "$stage0_rc" == 0 ]] || fail "Stage0 rejected the active static-alias provider: $stage0_output"
if grep -qF 'cannot propagate' <<< "$stage0_output"; then
    fail "Stage0 selected the inactive alias provider's ErrorSet: $stage0_output"
fi

stage1_native_output="$(env -u ELISA_STAGE1_TRIPLE -u ELISA_STAGE1_WASM "$RPT" < "$FIXTURE")"
grep -q '^D 0$' <<< "$stage1_native_output" || fail "Stage1 rejected the native fixture: $stage1_native_output"

stage1_output="$(ELISA_STAGE1_TRIPLE=wasm32-unknown-unknown "$RPT" < "$FIXTURE")"
grep -q '^P 0$' <<< "$stage1_output" || fail "Stage1 returned a nonzero process status: $stage1_output"
if grep -qF 'cannot propagate' <<< "$stage1_output"; then
    fail "Stage1 selected the inactive alias provider's ErrorSet: $stage1_output"
fi

echo "try static-alias family smoke OK"
