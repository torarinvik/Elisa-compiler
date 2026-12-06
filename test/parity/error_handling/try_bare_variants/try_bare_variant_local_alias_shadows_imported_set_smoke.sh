#!/usr/bin/env bash
# A local type alias shadows an imported same-named error set before bare-variant fallback.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

FIXTURE="$REPO_ROOT/test/repro/error_handling/try_bare_variants/try_bare_variant_local_alias_shadows_imported_set.elisa"
report="$("$RPT" < "$FIXTURE")"
rows="$(printf '%s\n' "$report" \
    | sed -E -n 's#^[[:space:]]*L([0-9]+) cannot propagate.*$#L\1#p' \
    | LC_ALL=C sort)"
expected_rows="$(cat <<'EOF'
L26
EOF
)"

grep -q '^D 1$' <<< "$report" || {
  printf 'local-alias shadowing smoke expected one controlled Try mismatch:\n%s\n' "$report" >&2
  exit 1
}
[[ "$rows" == "$expected_rows" ]] || {
  printf 'local-alias shadowing smoke diagnostics differ:\n%s\n%s\n' "$rows" "$report" >&2
  exit 1
}
grep -q 'cannot propagate ImportedAlias.Fault from a function returning ImportedAlias.Other' <<< "$report" || {
  printf 'Try did not resolve the bare variant after local alias shadowing:\n%s\n' "$report" >&2
  exit 1
}

printf 'bare-variant local-alias/import precedence smoke OK\n'
