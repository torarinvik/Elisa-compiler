#!/usr/bin/env bash
# EWR must resolve a selective import to its target in the module that installs it.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
STAGE1="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}"
bash "$REPO_ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN"
bash "$REPO_ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

fail() {
    echo "errorset wrapper sibling selective-import smoke FAIL: $1" >&2
    exit 1
}

# check_import FIXTURE LINE: both compilers refuse the wrapper return on LINE, and nothing else.
check_import() {
    local fixture="$REPO_ROOT/test/repro/error_handling/wrapper_return_visibility/$1.elisa" expected_rows="L$2"
    local stage0_output stage0_status=0 stage0_rows stage1_output stage1_rows
    stage0_output="$("$ELISACORE_BIN" -emit semantic "$fixture" 2>&1)" || stage0_status=$?
    [[ "$stage0_status" -ne 0 ]] || fail "$1: Stage0 accepted the mismatched wrapper return"
    stage0_rows="$(printf '%s\n' "$stage0_output" \
        | sed -E -n 's#^.*:([0-9]+):[0-9]+[^:]*: (cannot propagate|return type expects).*$#L\1#p' \
        | LC_ALL=C sort)"
    stage1_output="$("$RPT" < "$fixture")"
    stage1_rows="$(printf '%s\n' "$stage1_output" \
        | sed -E -n 's#^[[:space:]]*L([0-9]+) (cannot propagate|return type expects error\[).*$#L\1#p' \
        | LC_ALL=C sort)"
    [[ "$stage0_rows" == "$expected_rows" ]] || fail "$1: Stage0 diagnostics changed: $stage0_rows"
    [[ $(grep -cF "$fixture:" <<< "$stage0_output") == 1 ]] || fail "$1: Stage0 reported unexpected diagnostics: $stage0_output"
    grep -q '^D 1$' <<< "$stage1_output" || fail "$1: Stage1 reported an unexpected diagnostic count: $stage1_output"
    [[ "$stage1_rows" == "$expected_rows" ]] || fail "$1: Stage1 missed the target of the import: $stage1_output"
}

check_import errorset_wrapper_return_sibling_selective_import 21
# `using Services::member` looks its module up outwards from the module it stands in.
check_import errorset_wrapper_return_using_member 20

echo "errorset wrapper sibling selective-import smoke OK: an import resolves its provider path in the module that installs it"
