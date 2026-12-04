#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

# An expected type binds a return-clause ErrorSet parameter, as Stage0 does. Only the
# bare statement, the catch scrutinee and the parameter missing from its return clause
# stay uninferable.
report="$("$RPT" < "$REPO_ROOT/test/repro/error_handling/error_set_parameters/errorset_param_expected_type.elisa")"
diagnostic_count="$(grep -c 'cannot infer error-set parameter' <<< "$report" || true)"
if [[ "$diagnostic_count" != 3 ]] ||
   ! grep -Eq '^[[:space:]]*L50 cannot infer error-set parameter "R" for call to "wrap"' <<< "$report" ||
   ! grep -Eq '^[[:space:]]*L54 cannot infer error-set parameter "R" for call to "wrap"' <<< "$report" ||
   ! grep -Eq '^[[:space:]]*L61 cannot infer error-set parameter "O" for call to "opaque"' <<< "$report"; then
  printf 'errorset-parameter expected-type smoke failed; expected diagnostics on lines 50, 54, and 61 only:\n%s\n' "$report" >&2
  exit 1
fi

printf 'errorset-parameter expected-type smoke OK\n'
