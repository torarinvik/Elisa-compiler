# shellcheck shell=bash
# Gate profiles and recorded check times, sourced by test/parity/run_all.sh after it has read
# GATE_PROFILE. Needs REPO_ROOT.
#
# The full gate is the right cost before a COMMIT and the wrong cost for a one-line
# iteration, so `--profile NAME` runs a targeted subset. Every profile prints what it does NOT
# cover: a partial gate that reads like a full one is how a regression gets waved through, and
# the whole point of this suite is that it must not cry wolf OR go quiet. Keep `fast` to
# genuinely cheap checks: a profile called "fast" that is not fast will simply be avoided.
#
# A sharded check (see push_smoke in run_all.sh) belongs to a profile when its whole check
# does: `emit_fmt_parity_smoke.sh [3/8]` matches the patterns as `emit_fmt_parity_smoke.sh`.
#
#   emit       19s / 5 checks   the byte-parity emit oracles (tokens, ast, iface, fmt, deps)
#   parser     24s / 8 checks   lexer + parser acceptance, and the token/ast oracles
#   fast       44s / 16 checks  the emit oracles plus the genuinely cheap smokes
#   semantic  257s / 11 checks  analyzer diffs, diagnostics corpus, breadth baseline
#   backend     -  / codegen smokes + the gen3 fixpoint
#   answers     -  / the differential corpus + driver acceptance
#   easm        -  / the easm group
#   quick     every check whose last MEASURED time is <= ELISA_GATE_QUICK_MAX seconds
#             (default 120), plus any check never measured. Times come from
#             build/gate-timings.tsv (rewritten by every run) and fall back to the committed
#             test/parity/shared/gate_runner/gate_timings.tsv. On 2026-10-06 that kept 176 of 211 checks and cut
#             ~9.5 h of serial time to ~25 min; what it skipped is printed first.
#   only:PAT  the checks whose name matches the glob PAT (several separated by spaces; a `?`
#             matches the spaces inside a named check). test/parity/fast_check.sh runs the
#             checks a change reaches this way: `--profile 'only:emit_fmt_parity_smoke.sh'`
#             runs that sweep's shards on the pool with both caches.
#   full      everything. The ONLY profile a commit may rely on.
#
# ELISA_GATE_MAX_SECONDS caps any profile the way ELISA_GATE_QUICK_MAX caps `quick`: a check
# whose last measured time is over that many seconds is left out, and the run lists it first.
# test/parity/fast_check.sh sets it so the fix loop answers in minutes. ELISA_GATE_SKIP_TIMINGS
# names the table that cap reads instead of the gate's, and the run records its times there
# too: the fast check keeps its own, so a check is left out only for what it took the last
# time the fast check ran it (after an edit, with the caches the fix loop has), and a check
# it never ran runs once. A cold full gate's times say nothing about that.
#
# `answers` deserves its name: those two checks are the only ones in the entire suite that
# compare what the compiler COMPUTES rather than what it accepts. Every other profile can be
# fully green while stage1 silently returns a different number — which is exactly how the
# overload and const-enum wrong answers survived a 141-check gate and a byte-identical
# fixpoint. Treat a green partial profile as "I have not broken the obvious things", never
# as "this is correct".

# name-glob patterns per profile; a check runs when its NAME matches any pattern
profile_patterns() {
  case "$1" in
    fast)     echo 'emit_*_parity_smoke.sh unreachable_smoke.sh when_smoke.sh
                    benchmark_expression_loops_smoke.sh
                    match_*_smoke.sh struct_*_smoke.sh namespace_*_smoke.sh
                    slice_*_smoke.sh assign_target_smoke.sh' ;;
    answers)  echo 'behavioural* driver_acceptance_smoke.sh differential*' ;;
    backend)  echo 'backend_*_smoke.sh lambda_body_source_region_smoke.sh catch_error_union_local_scope_smoke.sh error_union_subset_capture_smoke.sh extern_fallible_ensure_smoke.sh extern_unsupported_ensure_decline_smoke.sh self_host_gen3_smoke.sh opt_pipeline_smoke.sh
                    array_*_smoke.sh slice_*_smoke.sh struct_*_smoke.sh' ;;
    parser)   echo 'lexer* parser* return_guard_style_smoke.sh
                    emit_tokens_parity_smoke.sh emit_ast_parity_smoke.sh' ;;
    semantic) echo 'semantic* diagnostics* sema_smoke.sh resolve_smoke.sh internal-suite*
                    diagnostic* unreachable_smoke.sh flow_strict_census_smoke.sh' ;;
    emit)     echo 'emit_*_parity_smoke.sh' ;;
    easm)     echo 'easm_*' ;;
    only:*)   echo "${1#only:}" ;;
    *)        echo '*' ;;
  esac
}

GATE_TIMINGS_LIVE="$REPO_ROOT/build/gate-timings.tsv"
GATE_TIMINGS_SEED="$REPO_ROOT/test/parity/shared/gate_runner/gate_timings.tsv"
QUICK_MAX="${ELISA_GATE_QUICK_MAX:-120}"
GATE_MAX_SECONDS="${ELISA_GATE_MAX_SECONDS:-}"
GATE_SKIP_TIMINGS="${ELISA_GATE_SKIP_TIMINGS:-}"
[[ "$GATE_PROFILE" == quick ]] && GATE_MAX_SECONDS="$QUICK_MAX"
# `SECONDS  NAME` for each check left out for its measured time.
SLOW_SKIPPED=()

# The last measured seconds for check NAME, or "" when it was never measured. A shard
# `BASE [K/N]` that was never measured on its own is estimated as BASE's time divided by N.
# The TABLEs are read in order, the first that knows NAME answering; by default the gate's
# live times, then the committed ones.
gate_recorded_time() {
  local file found="" name="$1" shard_count=1
  shift
  (( $# > 0 )) || set -- "$GATE_TIMINGS_LIVE" "$GATE_TIMINGS_SEED"
  if [[ "$name" =~ ^(.*)\ \[[0-9]+/([0-9]+)\]$ ]]; then
    shard_count="${BASH_REMATCH[2]}"
  fi
  for file in "$@"; do
    [[ -f "$file" ]] || continue
    found="$(awk -F'\t' -v n="$name" -v base="${name% \[*}" -v count="$shard_count" '
      $1 == n {exact = $2}
      count > 1 && $1 == base {whole = int(($2 + count - 1) / count)}
      END {print (exact != "" ? exact : whole)}' "$file")"
    [[ -n "$found" ]] && break
  done
  printf '%s' "$found"
}

# Does NAME belong to the active profile?
in_profile() {
  profile_names "$1" || return 1
  [[ -z "$GATE_MAX_SECONDS" ]] && return 0
  local measured
  measured="$(gate_recorded_time "$1" ${GATE_SKIP_TIMINGS:+"$GATE_SKIP_TIMINGS"})"
  [[ -z "$measured" || "$measured" -le "$GATE_MAX_SECONDS" ]] && return 0
  SLOW_SKIPPED+=("$(printf '%6ss  %s' "$measured" "$1")")
  return 1
}

# The active profile's patterns, split once for the profile named PROFILE_PATTERNS_FOR.
PROFILE_PATTERNS=() PROFILE_PATTERNS_FOR=""
# Does the active profile name NAME, whatever its measured time?
profile_names() {
  [[ "$GATE_PROFILE" == full || "$GATE_PROFILE" == quick ]] && return 0
  local pattern base_name="$1"
  # A shard `emit_fmt_parity_smoke.sh [3/8]` belongs where `emit_fmt_parity_smoke.sh` does.
  [[ "$base_name" =~ ^(.*)\ \[[0-9]+/[0-9]+\]$ ]] && base_name="${BASH_REMATCH[1]}"
  if [[ "$PROFILE_PATTERNS_FOR" != "$GATE_PROFILE" ]]; then
    # The patterns are globs over check names, not over files: split them without expanding.
    set -f
    PROFILE_PATTERNS=($(profile_patterns "$GATE_PROFILE"))
    set +f
    PROFILE_PATTERNS_FOR="$GATE_PROFILE"
  fi
  for pattern in ${PROFILE_PATTERNS[@]+"${PROFILE_PATTERNS[@]}"}; do
    # shellcheck disable=SC2053
    [[ "$base_name" == $pattern ]] && return 0
  done
  return 1
}

# Does the check whose command is CMD... run in this product phase (GATE_PRODUCT_PHASE, set
# by run_all.sh from ELISA_GATE_PRODUCT_PHASE)? A check script that never runs the Stage1
# product, directly or through a helper, says so on a line of its own, `# gate-product: none`;
# fast_check_smoke.sh holds each such script to it. `before` keeps only those checks, `after`
# only the others, and no phase keeps every check. The script is the command's first `.sh`
# argument other than the shard runner.
in_product_phase() {
  [[ -z "${GATE_PRODUCT_PHASE:-}" ]] && return 0
  local argument script=""
  for argument in "$@"; do
    if [[ "$argument" == *.sh && "${argument##*/}" != run_shard.sh ]]; then
      script="$argument"
      break
    fi
  done
  if [[ -n "$script" ]] && grep -qx '# gate-product: none' "$script" 2>/dev/null; then
    [[ "$GATE_PRODUCT_PHASE" == before ]]
  else
    [[ "$GATE_PRODUCT_PHASE" == after ]]
  fi
}
