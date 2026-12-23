# shellcheck shell=bash
# Gate profiles and recorded check times, sourced by test/parity/run_all.sh after it has read
# GATE_PROFILE. Needs REPO_ROOT.
#
# The full gate is the right cost before a commit and the wrong cost for a one-line change, so
# `--profile NAME` runs a subset. Every profile prints what it does not cover, so a partial run
# is never read as a full one. Keep `fast` to checks that are cheap.
#
# A sharded check (see push_smoke in run_all.sh) belongs to a profile when its whole check
# does: `opt_pipeline_smoke.sh [3/8]` matches the patterns as `opt_pipeline_smoke.sh`.
#
#   emit       the text reports against their expected outputs, and the emit oracles
#   parser     lexer + parser acceptance, the token oracle and the text reports
#   fast       the emit checks plus the genuinely cheap smokes
#   semantic   analyzer diffs, diagnostics corpus, breadth baseline
#   backend    codegen smokes + the gen3 fixpoint
#   answers    the differential corpus + driver acceptance
#   easm       the easm group
#   quick     every check whose last MEASURED time is <= ELISA_GATE_QUICK_MAX seconds
#             (default 120), plus any check never measured. Times come from
#             build/gate-timings.tsv (rewritten by every run) and fall back to the committed
#             test/parity/shared/gate_runner/gate_timings.tsv. What it skips is printed first.
#   only:PAT  the checks whose name matches the glob PAT (several separated by spaces; a `?`
#             matches the spaces inside a named check). test/parity/fast_check.sh runs the
#             checks a change reaches this way: `--profile 'only:opt_pipeline_smoke.sh'`
#             runs that sweep's shards on the pool with both caches.
#   full      every check except the nightly-only share below. The profile a commit relies on.
#   nightly   everything: full plus the gen3 fixpoint and the whole differential corpus. Run
#             it about every other day in the background, never to verify one change.
#
# `full` leaves out the two longest checks and part of a third. The gen3 fixpoint (three
# self-compiles in a row) runs only nightly; opt_pipeline checks -O3 on a quarter of its
# fixtures a day and leaves its compiler-source probes out (in every profile but nightly). The differential corpus runs one share of its shards a day,
# NIGHTLY_CORPUS_SHARES days covering every shard, so successive full gates still reach each
# program. ELISA_GATE_DAY sets the day number the share is picked by.
#
# ELISA_GATE_MAX_SECONDS caps any profile the way ELISA_GATE_QUICK_MAX caps `quick`: a check
# whose last measured time is over that many seconds is left out, and the run lists it first.
# test/parity/fast_check.sh sets it so the fix loop answers in minutes. ELISA_GATE_SKIP_TIMINGS
# names the table that cap reads instead of the gate's, and the run records its times there
# too: the fast check keeps its own, so a check is left out only for the least it ever took
# there (after an edit, with the caches the fix loop has), and a check it never ran runs once.
# A cold full gate's times say nothing about that, nor does one run on a busy machine.
#
# `answers` holds the only checks that compare what the two compilers' programs compute rather
# than what the compilers accept. Every other profile can pass while Stage1 returns a different
# number, so a passing partial profile never shows that a change is correct.

# name-glob patterns per profile; a check runs when its NAME matches any pattern
profile_patterns() {
  case "$1" in
    fast)     echo 'emit_*_parity_smoke.sh emit_report_expected_smoke.sh unreachable_smoke.sh when_smoke.sh
                    benchmark_expression_loops_smoke.sh
                    match_*_smoke.sh struct_*_smoke.sh namespace_*_smoke.sh
                    slice_*_smoke.sh assign_target_smoke.sh' ;;
    answers)  echo 'behavioural* driver_acceptance_smoke.sh differential*' ;;
    backend)  echo 'backend_*_smoke.sh lambda_body_source_region_smoke.sh catch_error_union_local_scope_smoke.sh error_union_subset_capture_smoke.sh extern_fallible_ensure_smoke.sh extern_unsupported_ensure_decline_smoke.sh self_host_gen3_smoke.sh opt_pipeline_smoke.sh
                    array_*_smoke.sh slice_*_smoke.sh struct_*_smoke.sh' ;;
    parser)   echo 'lexer* parser* return_guard_style_smoke.sh
                    emit_tokens_parity_smoke.sh emit_report_expected_smoke.sh' ;;
    semantic) echo 'semantic* diagnostics* resolve_smoke.sh internal-suite*
                    diagnostic* unreachable_smoke.sh flow_strict_census_smoke.sh' ;;
    emit)     echo 'emit_*_parity_smoke.sh emit_report_expected_smoke.sh' ;;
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

# `SECONDS  NAME` for each check full leaves to the nightly gate.
NIGHTLY_SKIPPED=()
NIGHTLY_CORPUS_SHARES=4
GATE_DAY="${ELISA_GATE_DAY:-$(( $(date +%s) / 86400 ))}"
# Checks that rotate a share of their own work by day read the same day number. Every
# profile but nightly checks -O3 on a quarter of the opt_pipeline fixtures
# (opt_pipeline_smoke.sh), so the fast check is not wider than the full gate; a caller's own
# ELISA_OPT_PIPELINE_O3_SHARES is kept.
export ELISA_GATE_DAY="$GATE_DAY"
if [[ "$GATE_PROFILE" != nightly && -z "${ELISA_OPT_PIPELINE_O3_SHARES:-}" ]]; then
  export ELISA_OPT_PIPELINE_O3_SHARES=4
fi
# The opt_pipeline probes that include the compiler's own sources (about 25 s of compiling
# each) run only nightly.
if [[ "$GATE_PROFILE" != nightly && -z "${ELISA_OPT_PIPELINE_COMPILER_PROBES:-}" ]]; then
  export ELISA_OPT_PIPELINE_COMPILER_PROBES=0
fi

# Is NAME one the full profile leaves to the nightly gate?
nightly_only() {
  [[ "$1" == self_host_gen3_smoke.sh ]] && return 0
  if [[ "$1" =~ ^behavioural\ differential\ corpus.*\[([0-9]+)/[0-9]+\]$ ]]; then
    (( (BASH_REMATCH[1] - 1) % NIGHTLY_CORPUS_SHARES != GATE_DAY % NIGHTLY_CORPUS_SHARES )) && return 0
  fi
  return 1
}

# Does NAME belong to the active profile?
in_profile() {
  profile_names "$1" || return 1
  if [[ "$GATE_PROFILE" == full ]] && nightly_only "$1"; then
    NIGHTLY_SKIPPED+=("$(printf '%6ss  %s' "$(gate_recorded_time "$1")" "$1")")
    return 1
  fi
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
  [[ "$GATE_PROFILE" == full || "$GATE_PROFILE" == nightly || "$GATE_PROFILE" == quick ]] && return 0
  local pattern base_name="$1"
  # A shard `opt_pipeline_smoke.sh [3/8]` belongs where `opt_pipeline_smoke.sh` does.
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
