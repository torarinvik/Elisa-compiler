#!/usr/bin/env bash
# The fix loop's compiler check: is the compiler still right where this change reaches?
#
#   test/parity/fast_check.sh [--since REF | --for PATH...] [--also PATTERN]... [--list] [--accept]
#
# 1. Rebuilds bin/elisac-stage1 with `scripts/elisac_stage1.sh --rebuild` when the product is
#    stale against the sources. A rebuild bootstraps from this checkout's previous product,
#    which takes minutes where a Stage0 seed takes much longer.
# 2. Picks the checks that cover the files changed since REF (default HEAD: the uncommitted
#    edits, untracked files included), or the files named with `--for PATH`.
#    fast_check_areas.tsv maps source folders to checks. A changed test file runs the smokes
#    beside it and the smokes that name it or its folder; a changed regression program in
#    test/repro also runs the sweeps over them. The core checks in that table always run.
#    `--also PATTERN` adds the checks whose name matches the glob PATTERN.
# 3. Runs them on the gate's pool (`run_all.sh --profile 'only:…'`), so a sweep's shards
#    spread over the jobs and the Stage0 oracle answers come from its cache.
# 4. Compares each check with build/fast-check/baseline. A check that passed there and fails
#    now is a NEW failure. For a check that fails in both, the lines of its log that appeared
#    or went away are printed, so one more differing fixture shows up even inside a check
#    that was already red. A check seen for the first time records its result as its
#    baseline. `--accept` makes this run's results the baseline, for instance after a fix
#    is committed.
#
# The exit status is 1 when a check fails that passed in the baseline or a failing check
# shows new failure lines, else 0. `--list` prints the chosen checks and stops.
#
# A green fast check means the change broke nothing it reaches; it is not a commit gate. The
# full gate (`run_all.sh --profile full`) still runs before a fold, in the background.
# run_all.sh reads the same environment as always: ELISA_CORE names the Stage0 checkout.
set -euo pipefail
# Check patterns are globs over check names; never expand them against files.
set -f
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
AREAS="$REPO_ROOT/test/parity/shared/gate_runner/fast_check_areas.tsv"
STATE="$REPO_ROOT/build/fast-check"
cd "$REPO_ROOT"

since=HEAD
given_files=()
extra_patterns=()
list_only=0
accept=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --since) since="$2"; shift 2 ;;
    --for) given_files+=("$2"); shift 2 ;;
    --also) extra_patterns+=("$2"); shift 2 ;;
    --list) list_only=1; shift ;;
    --accept) accept=1; shift ;;
    *) echo "usage: $0 [--since REF | --for PATH...] [--also PATTERN]... [--list] [--accept]" >&2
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
if ! bash scripts/assert_stage1_fresh.sh "$REPO_ROOT/bin/elisac-stage1" 2>/dev/null; then
  echo "fast check: the product is stale; rebuilding it from the previous product" >&2
  env -u ELISACORE_BIN bash scripts/elisac_stage1.sh --rebuild
fi
mkdir -p "$STATE/baseline"
run_output="$STATE/last-run.txt"
gate_status=0
bash test/parity/run_all.sh --profile "only:$selected" 2>&1 | tee "$run_output" || gate_status=$?

# ---------------------------------------------------------------- COMPARE
# A log line with what varies between identical runs replaced: paths, times, generated names.
# A failure log starts with its gate row, `FAIL<tab>SECONDS<tab>NAME`, whose seconds vary too.
normalize_log() {
  sed -E -e "s#$(printf '%s' "$REPO_ROOT" | sed 's/[.[\*^$#]/\\&/g')#<repo>#g" \
    -e 's/^(ok|FAIL)	[0-9]+	/\1	<time>	/' \
    -e 's#/(private/)?(var/folders|tmp)/[^ :]*#<temporary>#g' \
    -e 's/[0-9]+(\.[0-9]+)?(ms|s)\b/<time>/g' -e 's/__auto_[0-9]+/__auto_N/g' \
    -e 's/0x[0-9a-f]{6,}/<address>/g' "$1" | LC_ALL=C sort -u
}
file_name_of() { printf '%s' "$1" | tr -c 'A-Za-z0-9_.-' '_'; }

new_failures=0 fixed=0 changed=0 same=0 recorded=0
report=""
# The live rows of run_all.sh: `  ok      0s  NAME` or `  FAIL   12s  NAME (cached …)`.
while IFS=$'\t' read -r status name; do
  file="$(file_name_of "$name")"
  current="$STATE/current.$file.lines"
  : > "$current"
  [[ "$status" == FAIL && -f build/gate-failures/$file.log ]] && normalize_log "build/gate-failures/$file.log" > "$current"
  if [[ ! -f "$STATE/baseline/$file.status" ]]; then
    recorded=$((recorded + 1))
    report+="  baseline     $name: $status"$'\n'
    printf '%s\n' "$status" > "$STATE/baseline/$file.status"
    mv "$current" "$STATE/baseline/$file.lines"
    continue
  fi
  before="$(<"$STATE/baseline/$file.status")"
  if [[ "$before" == ok && "$status" == FAIL ]]; then
    new_failures=$((new_failures + 1))
    report+="  NEW FAILURE  $name"$'\n'"$(sed -n '1,12s/^/      /p' "$current")"$'\n'
  elif [[ "$before" == FAIL && "$status" == ok ]]; then
    fixed=$((fixed + 1))
    report+="  fixed        $name"$'\n'
  elif [[ "$status" == FAIL ]]; then
    appeared="$(comm -13 "$STATE/baseline/$file.lines" "$current")"
    gone="$(comm -23 "$STATE/baseline/$file.lines" "$current")"
    if [[ -n "$appeared" ]]; then
      changed=$((changed + 1))
      report+="  NEW LINES    $name"$'\n'"$(head -12 <<< "$appeared" | sed 's/^/      + /')"$'\n'
    else
      same=$((same + 1))
    fi
    [[ -n "$gone" ]] && report+="  lines gone   $name"$'\n'"$(head -6 <<< "$gone" | sed 's/^/      - /')"$'\n'
  fi
  if [[ "$accept" == 1 ]]; then
    printf '%s\n' "$status" > "$STATE/baseline/$file.status"
    mv "$current" "$STATE/baseline/$file.lines"
  else
    rm -f "$current"
  fi
done < <(sed -n -E 's/^  (ok|FAIL) +[0-9]+s  (.*)$/\1\t\2/p' "$run_output" |
         sed -E 's/ \(cached( failure)?\)$//')

echo "----------------------------------------"
echo "fast check against $STATE/baseline:"
printf '%s' "$report"
echo "  $new_failures new failures, $changed failing checks with new lines, $fixed fixed," \
     "$same failing as before, $recorded recorded as baseline"
[[ "$accept" == 1 ]] && echo "  this run is now the baseline"
[[ "$gate_status" -gt 1 ]] && { echo "fast check: run_all.sh stopped with status $gate_status" >&2; exit "$gate_status"; }
[[ $((new_failures + changed)) -eq 0 ]]
