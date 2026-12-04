#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

report="$("$RPT" < "$REPO_ROOT/test/repro/error_handling/error_union_resolution/error_union_static_import_order_offset_zero.elisa")"
if grep -q 'error union result must be handled' <<< "$report"; then
  printf 'ErrorUnion import-order smoke failed; a later import replaced the first source binding:\n%s\n' "$report" >&2
  exit 1
fi

printf 'ErrorUnion offset-zero import-order smoke OK\n'
