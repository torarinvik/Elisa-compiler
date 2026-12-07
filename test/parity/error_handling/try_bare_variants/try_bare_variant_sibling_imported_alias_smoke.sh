#!/usr/bin/env bash
# A sibling module's selective ErrorSet-alias import does not reach Origin: an import
# counts only in its own module and the modules inside it (docs/language imports).
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
STAGE1="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}"
bash "$REPO_ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN"
bash "$REPO_ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

FIXTURE="$REPO_ROOT/test/repro/error_handling/try_import_visibility/try_bare_variant_sibling_imported_alias.elisa"
set +e
stage0_output="$("$ELISACORE_BIN" -emit semantic "$FIXTURE" 2>&1)"
stage0_status=$?
set -e
[[ "$stage0_status" -ne 0 ]] || {
  printf 'Stage0 accepted an ErrorSet alias imported only by a sibling module:\n%s\n' "$stage0_output" >&2
  exit 1
}

# Both compilers report the alias as unknown where Origin names it, and nothing else.
stage0_rows="$(printf '%s\n' "$stage0_output" \
    | sed -E -n 's#^.*:([0-9]+):[0-9]+-[0-9]+: unknown error set or variant "AliasExpected"$#L\1#p' \
    | LC_ALL=C sort)"
stage1_output="$("$RPT" < "$FIXTURE")"
stage1_rows="$(printf '%s\n' "$stage1_output" \
    | sed -E -n 's#^[[:space:]]*L([0-9]+) unknown error set or variant "AliasExpected"$#L\1#p' \
    | LC_ALL=C sort)"
expected_rows='L10'

[[ "$stage0_rows" == "$expected_rows" ]] || {
  printf 'Stage0 sibling imported-alias diagnostics differ:\n%s\n%s\n' "$stage0_rows" "$stage0_output" >&2
  exit 1
}
[[ "$stage1_rows" == "$expected_rows" ]] || {
  printf 'Stage1 sibling imported-alias diagnostics differ:\n%s\n%s\n' "$stage1_rows" "$stage1_output" >&2
  exit 1
}
if grep -qF 'cannot propagate' <<< "$stage0_output$stage1_output"; then
  printf 'a compiler resolved the sibling-imported alias:\n%s\n%s\n' "$stage0_output" "$stage1_output" >&2
  exit 1
fi

printf 'bare-variant sibling imported-alias smoke OK: neither compiler lets a sibling import reach Origin\n'
