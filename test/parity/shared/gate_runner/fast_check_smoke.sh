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
# (`push "NAME" …` and `push_sweep "NAME" …`).
check_names="$(
  find "$ROOT/test/parity" -name '*_smoke.sh' -exec basename {} \;
  sed -n -E 's/^push(_sweep)? "([^"]+)".*/\2/p' "$ROOT/test/parity/run_all.sh"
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

# The time cap reads the fast check's own table when it has one. A check the gate measured
# cold at 500 s but the fast check ran in 40 s runs; one the fast check never ran runs once;
# one the fast check itself saw take 300 s is left out. Without the table, the gate decides.
timing_root="$(mktemp -d)"
trap 'rm -rf "$timing_root"' EXIT
mkdir -p "$timing_root/build"
printf 'quick after edits\t500\nnever in a fast check\t500\nslow everywhere\t500\n' \
  > "$timing_root/build/gate-timings.tsv"
printf 'quick after edits\t40\nslow everywhere\t300\n' > "$timing_root/fast-timings.tsv"
# The checks of PROFILE that a 120 s cap keeps, one per line, reading SKIP_TABLE if given.
kept_checks() {
  (
    set +f
    REPO_ROOT="$timing_root" GATE_PROFILE='only:*' ELISA_GATE_MAX_SECONDS=120 \
      ELISA_GATE_SKIP_TIMINGS="$1"
    # shellcheck source=gate_profiles.sh
    source "$ROOT/test/parity/shared/gate_runner/gate_profiles.sh"
    for name in 'quick after edits' 'never in a fast check' 'slow everywhere'; do
      in_profile "$name" && echo "$name"
    done
    true
  )
}
[[ "$(kept_checks "$timing_root/fast-timings.tsv" | tr '\n' ,)" == 'quick after edits,never in a fast check,' ]] ||
  fail "the fast check's times did not decide: $(kept_checks "$timing_root/fast-timings.tsv" | tr '\n' ,)"
[[ -z "$(kept_checks "")" ]] || fail "without its own table the gate's times did not decide: $(kept_checks "" | tr '\n' ,)"

# A check marked `# gate-product: none` runs while the product is rebuilt, so neither it nor a
# helper it sources or runs may reach the product: its path, ELISA_STAGE1_BIN, or the reporter
# built from it. Comment lines are not code.
product_reference='elisac-stage1|elisac_stage1|STAGE1_BIN|parse_report|stage1_report'
# The non-comment lines of FILE that reach the product.
product_lines() { grep -v '^[[:space:]]*#' "$1" | grep -E "$product_reference" || true; }
marked=0
while IFS= read -r script; do
  marked=$((marked + 1))
  [[ -z "$(product_lines "$script")" ]] || fail "$script is marked gate-product: none but reaches the product"
  while IFS= read -r helper_name; do
    while IFS= read -r helper; do
      [[ -z "$(product_lines "$helper")" ]] ||
        fail "$script is marked gate-product: none but its helper $helper reaches the product"
    done < <(find "$ROOT/test" "$ROOT/scripts" "$ROOT/tools" -name "$helper_name" -type f)
  done < <(grep -v '^[[:space:]]*#' "$script" | grep -oE '[A-Za-z0-9_.-]+\.(sh|py)\b' | sort -u)
done < <(grep -rlx --include='*.sh' '# gate-product: none' "$ROOT/test/parity")
(( marked > 0 )) || fail "no check is marked gate-product: none"

echo "fast_check_smoke: OK ($patterns_checked table globs name checks; selection and time-cap cases pass; $marked checks run without the product)"
