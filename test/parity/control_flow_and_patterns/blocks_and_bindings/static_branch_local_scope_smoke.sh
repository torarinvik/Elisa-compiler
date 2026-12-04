#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

# The inactive arm's `result = 1` is never analyzed. The active arm shares the
# function body's statement list, so its `result = 2` redefines a same-list local.
report="$("$RPT" < "$REPO_ROOT/test/repro/modules_and_visibility/static_scopes/static_branch_local_scope.elisa")"
if ! grep -q '^D 1$' <<< "$report" ||
   ! grep -Eq '^[[:space:]]*L12 duplicate local "result"' <<< "$report"; then
  printf 'static-branch local-scope smoke failed; expected only the active arm'"'"'s duplicate local on line 12:\n%s\n' "$report" >&2
  exit 1
fi

printf 'static-branch local-scope smoke OK\n'
