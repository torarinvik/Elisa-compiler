#!/usr/bin/env bash
# The fix loop's compiler check: is the compiler still right where this change reaches?
#
#   test/parity/fast_check.sh [--since REF | --for PATH...] [--also PATTERN]... [--slow] [--list] [--accept]
#
# 1. Rebuilds bin/elisac-stage1 with `scripts/elisac_stage1.sh --rebuild` when the product is
#    stale against the sources. A rebuild bootstraps from this checkout's previous product,
#    which takes minutes where a Stage0 seed takes much longer. The chosen checks that never
#    run the product (`# gate-product: none`) run while it is rebuilt, the others after.
# 2. Picks the checks that cover the files changed since REF (default HEAD: the uncommitted
#    edits, untracked files included), or the files named with `--for PATH`.
#    fast_check_areas.tsv maps source folders to checks. A changed test file runs the smokes
#    beside it and the smokes that name it or its folder; a changed regression program in
#    test/repro also runs the sweeps over them. The core checks in that table always run.
#    `--also PATTERN` adds the checks whose name matches the glob PATTERN.
# 3. Runs them on the gate's pool (`run_all.sh --profile 'only:…'`), so a sweep's shards
#    spread over the jobs and the Stage0 oracle answers come from its cache. A check that
#    took over ELISA_FAST_CHECK_MAX_SECONDS (default 120) the last time a fast check ran it
#    is left to the full gate and listed; build/fast-check/timings.tsv keeps those times, so
#    a check the fast check never ran runs once, whatever a cold full gate measured for it.
#    Of each sweep it runs one shard, a different one on every run
#    (ELISA_GATE_SWEEP_SAMPLE), so successive runs cover the whole sweep; the shard is split
#    into one smaller shard per pool worker, so they share it. `--slow` runs the slow checks
#    and every shard too.
# 4. Compares each check with build/fast-check/baseline (gate_compare.sh in
#    test/parity/shared/gate_runner). A check that passed there and fails now is a NEW
#    failure. For a check that fails in both, the lines of its log that appeared or went
#    away are printed, so one more differing fixture shows up even inside a check that was
#    already red. A check seen for the first time records its result as its baseline.
#    `--accept` makes this run's results the baseline, for instance after a fix is committed.
#
# The exit status is 1 when a check fails that passed in the baseline or a failing check
# shows new failure lines, else 0. `--list` prints the chosen checks and stops.
#
# A green fast check means the change broke nothing it reaches; it is not a commit gate. The
# full gate (`run_all.sh --profile full`) still runs before a fold, in the background.
# run_all.sh reads the same environment as always: ELISA_CORE names the Stage0 checkout.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
. "$REPO_ROOT/scripts/platform.sh"
# Check patterns are globs over check names; never expand them against files.
set -f
AREAS="$REPO_ROOT/test/parity/shared/gate_runner/fast_check_areas.tsv"
STATE="$REPO_ROOT/build/fast-check"
cd "$REPO_ROOT"

since=HEAD
given_files=()
extra_patterns=()
list_only=0
accept_flag=""
max_seconds="${ELISA_FAST_CHECK_MAX_SECONDS:-120}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --since) since="$2"; shift 2 ;;
    --for) given_files+=("$2"); shift 2 ;;
    --also) extra_patterns+=("$2"); shift 2 ;;
    --slow) max_seconds=""; shift ;;
    --list) list_only=1; shift ;;
    --accept) accept_flag=--accept; shift ;;
    *) echo "usage: $0 [--since REF | --for PATH...] [--also PATTERN]... [--slow] [--list] [--accept]" >&2
       exit 2 ;;
  esac
done

# ---------------------------------------------------------------- WHICH CHECKS
core_patterns="$(awk -F'\t' '$1 == "CORE" { print $2 }' "$AREAS")"

# The check patterns of the first table row whose path glob matches the changed PATH.
patterns_for_path() {
  local path="$1" path_glob checks
  while IFS=$'\t' read -r path_glob checks; do
    [[ -z "$path_glob" || "$path_glob" == \#* || "$path_glob" == CORE ]] && continue
    # shellcheck disable=SC2053
    [[ "$path" == $path_glob ]] || continue
    if [[ "$checks" == TEST ]]; then
      patterns_for_test_file "$path"
    else
      printf '%s\n' ${checks//CORE/$core_patterns}
    fi
    return 0
  done < "$AREAS"
}

# The smokes whose text names TEXT, by file name.
smokes_naming() {
  grep -rlF --include='*_smoke.sh' -e "$1" test/parity | xargs -n1 basename
}

# The smokes that exercise a changed test file: itself when it is a smoke, the smokes beside
# it, the smokes that name it or its folder, and for a regression program in test/repro the
# sweeps over all of them. A folder is matched only below test/AREA/, since nearly every
# smoke names test/parity or test/fixtures.
patterns_for_test_file() {
  local path="$1" folder
  folder="$(dirname -- "$path")"
  [[ "$path" == *_smoke.sh ]] && basename -- "$path"
  [[ -d "$folder" ]] && find "$folder" -maxdepth 1 -name '*_smoke.sh' -exec basename {} \;
  smokes_naming "$(basename -- "$path")"
  [[ "$folder" == test/*/*/* ]] && smokes_naming "$folder"
  if [[ "$path" == test/repro/*.elisa && "$path" != */borrow_and_escape_suites/* ]]; then
    smokes_naming 'regression_programs.sh'
  fi
  return 0
}

# The core patterns, the added ones, and the patterns of every changed file, one per line.
patterns_for_change() {
  local path
  printf '%s\n' $core_patterns ${extra_patterns[@]+"${extra_patterns[@]}"}
  while IFS= read -r path; do
    [[ -n "$path" ]] && patterns_for_path "$path"
  done <<< "$changed_files"
}

if [[ ${#given_files[@]} -gt 0 ]]; then
  changed_files="$(printf '%s\n' "${given_files[@]}")"
  change_source="given with --for"
else
  changed_files="$({ git diff --name-only "$since" --; git ls-files --others --exclude-standard; } | LC_ALL=C sort -u)"
  change_source="changed since $since"
fi
selected="$(patterns_for_change)"
# One pattern per line; `?` stands for the spaces inside named checks.
selected="$(printf '%s\n' $selected | LC_ALL=C sort -u | tr '\n' ' ')"
echo "fast check: $(grep -c . <<< "$changed_files" || true) files $change_source, these checks:"
printf '  %s\n' $selected
[[ "$list_only" == 1 ]] && exit 0

# ---------------------------------------------------------------- REBUILD AND RUN
mkdir -p "$STATE/baseline"
run_output="$STATE/last-run.txt"
# The shard of each sweep this run checks: the next one after the last run's.
sample=""
if [[ -n "$max_seconds" ]]; then
  sample=$(( $(cat "$STATE/sweep-sample" 2>/dev/null || echo 0) + 1 ))
  echo "$sample" > "$STATE/sweep-sample"
fi
# run_checks PHASE [NICENESS]: the chosen checks of product PHASE (ELISA_GATE_PRODUCT_PHASE in
# run_all.sh); given NICENESS, that much lower in priority than this script (elisa_lower_priority).
run_checks() {
  local run=(bash test/parity/run_all.sh --profile "only:$selected")
  [[ -n "${2:-}" ]] && run=(elisa_lower_priority "$2" "${run[@]}")
  ELISA_GATE_PRODUCT_PHASE="$1" ELISA_GATE_MAX_SECONDS="$max_seconds" ELISA_GATE_SWEEP_SAMPLE="$sample" \
  ELISA_GATE_SKIP_TIMINGS="$STATE/timings.tsv" "${run[@]}" 2>&1
}
# A stale product is rebuilt, and the chosen checks that never run it (`# gate-product: none`)
# run meanwhile on a pool of their own, ELISA_FAST_CHECK_EARLY_JOBS wide (default 2): the
# rebuild spends its first half on one core. They run at a lower priority
# (ELISA_FAST_CHECK_EARLY_NICENESS steps, default 10, and on macOS the utility QoS clamp), so
# they take the cores the rebuild leaves idle rather than slowing the rebuild every other check
# waits for. The other checks run once the product is new.
phase=""
before_product=""
before_output="$STATE/before-product.txt"
before_failures="$STATE/before-product-failures"
if ! bash scripts/assert_stage1_fresh.sh "$REPO_ROOT/bin/elisac-stage1" 2>/dev/null; then
  echo "fast check: the product is stale; rebuilding it from the previous product, with the checks that never run it alongside" >&2
  rm -rf "$before_failures"
  # Its own process group, so a failed rebuild stops the whole early run, workers included.
  set -m
  ELISA_GATE_JOBS="${ELISA_FAST_CHECK_EARLY_JOBS:-2}" ELISA_GATE_FAILURE_DIR="$before_failures" \
    run_checks before "${ELISA_FAST_CHECK_EARLY_NICENESS:-10}" > "$before_output" &
  before_product=$!
  set +m
  trap '[[ -n "$before_product" ]] && kill -- "-$before_product" 2>/dev/null' EXIT
  env -u ELISACORE_BIN bash scripts/elisac_stage1.sh --rebuild
  phase=after
fi
gate_status=0
run_checks "$phase" | tee "$run_output" || gate_status=$?
if [[ -n "$before_product" ]]; then
  before_status=0
  wait "$before_product" || before_status=$?
  before_product=""
  echo "fast check: the checks that ran while the product was rebuilt:"
  tee -a "$run_output" < "$before_output"
  mkdir -p build/gate-failures
  [[ -d "$before_failures" ]] && cp "$before_failures"/*.log build/gate-failures/ 2>/dev/null
  (( before_status > gate_status )) && gate_status="$before_status"
fi

# ---------------------------------------------------------------- COMPARE
compare_status=0
bash test/parity/shared/gate_runner/gate_compare.sh "$STATE/baseline" "$run_output" \
  build/gate-failures "$REPO_ROOT" ${accept_flag:+"$accept_flag"} || compare_status=$?
[[ "$gate_status" -gt 1 ]] && { echo "fast check: run_all.sh stopped with status $gate_status" >&2; exit "$gate_status"; }
exit "$compare_status"
