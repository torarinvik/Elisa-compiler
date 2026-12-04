#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
FIXTURE="$REPO_ROOT/test/repro/error_handling/error_set_parameters/errorset_param_nested_expression.elisa"

report="$("$RPT" < "$FIXTURE")"
diagnostic_count="$(grep -c 'cannot infer error-set parameter' <<< "$report" || true)"
if [[ "$diagnostic_count" != 4 ]] ||
   ! grep -Eq '^[[:space:]]*L14 cannot infer error-set parameter "R" for call to "wrap"' <<< "$report" ||
   ! grep -Eq '^[[:space:]]*L16 cannot infer error-set parameter "O" for call to "opaque"' <<< "$report" ||
   ! grep -Eq '^[[:space:]]*L29 cannot infer error-set parameter "Q" for call to "wrap"' <<< "$report" ||
   ! grep -Eq '^[[:space:]]*L36 cannot infer error-set parameter "Q" for call to "wrap"' <<< "$report"; then
  printf 'errorset-parameter nested-expression smoke failed; expected diagnostics on lines 14, 16, 29, and 36:\n%s\n' "$report" >&2
  exit 1
fi

printf 'errorset-parameter nested-expression smoke OK\n'
