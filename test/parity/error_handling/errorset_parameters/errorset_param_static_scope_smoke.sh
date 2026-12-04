#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

report="$("$RPT" < "$REPO_ROOT/test/repro/error_handling/error_set_parameters/errorset_param_static_scope.elisa")"
diagnostic_count="$(grep -c 'cannot infer error-set parameter' <<< "$report" || true)"
if [[ "$diagnostic_count" != 1 ]] || ! grep -Eq '^[[:space:]]*L24 cannot infer error-set parameter "A" for call to "active_wrap"' <<< "$report"; then
  printf 'errorset-parameter static-scope smoke failed; expected only the active call diagnostic on line 24:\n%s\n' "$report" >&2
  exit 1
fi

printf 'errorset-parameter static-scope smoke OK\n'
