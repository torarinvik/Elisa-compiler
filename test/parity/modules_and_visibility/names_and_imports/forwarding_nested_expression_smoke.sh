#!/usr/bin/env bash
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
STAGE1="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}"
bash "$REPO_ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN"
bash "$REPO_ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
fixture="$REPO_ROOT/test/repro/functions_and_calls/overloads_and_arguments/forwarding_nested_expression.elisa"
set +e
core_output="$("$ELISACORE_BIN" -emit semantic "$fixture" 2>&1)"
core_status=$?
set -e
expected='call argument forwarding `..` is not supported for variadic function "variadic"'
[[ "$core_status" -ne 0 && "$core_output" == *"$expected"* ]] || {
  printf 'Stage0 did not reject nested variadic forwarding:\n%s\n' "$core_output" >&2
  exit 1
}
report="$("$RPT" < "$fixture")"
[[ "$(printf '%s\n' "$report" | sed -n '/^D /p')" == 'D 1' && "$report" == *"L5 $expected"* ]] || {
  printf 'Stage1 did not reject nested variadic forwarding:\n%s\n' "$report" >&2
  exit 1
}
echo 'forwarding nested expression smoke OK'
