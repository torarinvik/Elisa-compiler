#!/usr/bin/env bash
# test/parity/fast_check.sh picks its checks from fast_check_areas.tsv. A renamed or deleted
# check would silently drop out of every fast check, so every check glob in the table must
# still name a check run_all.sh has. A few changed paths must also select what covers them.
set -euo pipefail
set -f
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
FAST_CHECK="$ROOT/test/parity/fast_check.sh"
AREAS="$ROOT/test/parity/shared/gate_runner/fast_check_areas.tsv"
fail() { echo "fast_check_smoke: FAIL $*" >&2; exit 1; }

# Every check name run_all.sh can run: the smokes by file name, then the named checks
# (`push "NAME" …` and the quoted names of the oracle lane).
check_names="$(
  find "$ROOT/test/parity" -name '*_smoke.sh' -exec basename {} \;
  sed -n -E -e 's/^push "([^"]+)".*/\1/p' -e 's/^  "([^"$]+)"$/\1/p' "$ROOT/test/parity/run_all.sh"
)"
grep -qxF 'parser acceptance parity (stage1 == stage0)' <<< "$check_names" ||
  fail "could not read the named checks from run_all.sh"

patterns_checked=0
while IFS=$'\t' read -r path_glob checks; do
  [[ -z "$path_glob" || "$path_glob" == \#* ]] && continue
  for pattern in $checks; do
    [[ "$pattern" == CORE || "$pattern" == TEST ]] && continue
    patterns_checked=$((patterns_checked + 1))
    matched=0
    while IFS= read -r name; do
      # shellcheck disable=SC2053
      if [[ "$name" == $pattern ]]; then matched=1; break; fi
    done <<< "$check_names"
    [[ "$matched" == 1 ]] || fail "row $path_glob: no check is named like $pattern"
  done
done < "$AREAS"

# The check globs fast_check.sh chooses for one changed PATH, one per line.
chosen_for() {
  bash "$FAST_CHECK" --list --for "$1" | tail -n +2 | sed 's/^  //'
}
expect() {
  local path="$1" chosen wanted
  shift
  chosen="$(chosen_for "$path")"
  for wanted in "$@"; do
    grep -qxF -- "$wanted" <<< "$chosen" || fail "$path: $wanted is not among: $(tr '\n' ' ' <<< "$chosen")"
  done
}
expect_not() {
  local path="$1" chosen
  chosen="$(chosen_for "$path")"
  ! grep -qxF -- "$2" <<< "$chosen" || fail "$path: $2 should not run for it"
}

expect src/driver/formatter/emit_fmt_stmt.elisa emit_fmt_parity_smoke.sh 'parser?acceptance?parity*' stage1_product_smoke.sh
expect src/backend/expressions/codegen_expr_refinement.elisa 'backend_*' 'lexer?parity*'
expect src/backend/easm/easm_model.elisa 'easm_*'
expect_not src/backend/easm/easm_model.elisa 'backend_*'
expect docs/development/README.md 'semantic?acceptance?parity*' emit_ast_parity_smoke.sh
expect_not docs/development/README.md emit_fmt_parity_smoke.sh
expect test/parity/lexer_and_parser/parser_ast_tests/parser_ast_typestate.elisa parser_ast_smoke.sh
expect test/repro/error_handling/catch_aliases_and_branches/catch_binder_shadows_name.elisa \
  catch_binder_shadows_name_smoke.sh emit_fmt_parity_smoke.sh opt_pipeline_smoke.sh
expect_not test/repro/error_handling/catch_aliases_and_branches/catch_binder_shadows_name.elisa sema_smoke.sh

echo "fast_check_smoke: OK ($patterns_checked table globs name checks; selection cases pass)"
