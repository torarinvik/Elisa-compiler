#!/usr/bin/env bash
# Compares a gate run with a baseline, so a gate that already has failing checks still says
# whether a change broke something.
#
#   gate_compare.sh BASELINE_DIR RUN_OUTPUT FAILURE_DIR REPO_ROOT [--accept]
#
# RUN_OUTPUT is what run_all.sh printed, with one row per check: `  ok      0s  NAME` or
# `  FAIL   12s  NAME`. FAILURE_DIR holds the whole log of each failing check
# (build/gate-failures/NAME.log). BASELINE_DIR keeps one status and one set of failure lines
# per check. REPO_ROOT is the checkout the logs name, which the comparison ignores.
#
# A check that passed in the baseline and fails now is a NEW failure. For a check that fails
# in both, the lines of its log that appeared or went away are printed, so one more differing
# fixture shows up even inside a check that was already red. A check seen for the first time
# records its result as its baseline. `--accept` makes this run's results the baseline.
#
# The exit status is 1 when a check fails that passed in the baseline or a failing check shows
# new failure lines, else 0.
set -euo pipefail
[[ $# -ge 4 ]] || { echo "usage: gate_compare.sh BASELINE_DIR RUN_OUTPUT FAILURE_DIR REPO_ROOT [--accept]" >&2; exit 2; }
baseline="$1" run_output="$2" failure_dir="$3" repo_root="$4"
accept=0; [[ "${5:-}" == --accept ]] && accept=1
mkdir -p "$baseline"

# A log line with what varies between identical runs replaced: paths, times, generated names.
# A failure log starts with its gate row, `FAIL<tab>SECONDS<tab>NAME`, whose seconds vary too.
# The lines naming which Stage0 binary a check used depend on how it was called, not on what
# it found, so they are left out.
normalize_log() {
  sed -E -e '/^(using pinned elisac|Stage0 provenance is current): /d' \
    -e "s#$(printf '%s' "$repo_root" | sed 's/[.[\*^$#]/\\&/g')#<repo>#g" \
    -e 's/^(ok|FAIL)	[0-9]+	/\1	<time>	/' \
    -e 's#/(private/)?(var/folders|tmp)/[^ :]*#<temporary>#g' \
    -e 's/[0-9]+(\.[0-9]+)?(ms|s)\b/<time>/g' -e 's/__auto_[0-9]+/__auto_N/g' \
    -e 's/0x[0-9a-f]{6,}/<address>/g' "$1" | LC_ALL=C sort -u
}
file_name_of() { printf '%s' "$1" | tr -c 'A-Za-z0-9_.-' '_'; }

new_failures=0 now_skipped=0 fixed=0 changed=0 same=0 recorded=0
report=""
while IFS=$'\t' read -r status name; do
  file="$(file_name_of "$name")"
  current="$baseline/current.$file.lines"
  : > "$current"
  [[ "$status" == FAIL && -f "$failure_dir/$file.log" ]] && normalize_log "$failure_dir/$file.log" > "$current"
  if [[ ! -f "$baseline/$file.status" ]]; then
    recorded=$((recorded + 1))
    printf '%s\n' "$status" > "$baseline/$file.status"
    mv "$current" "$baseline/$file.lines"
    continue
  fi
  before="$(<"$baseline/$file.status")"
  if [[ "$before" != FAIL && "$status" == FAIL ]]; then
    new_failures=$((new_failures + 1))
    report+="  NEW FAILURE  $name"$'\n'"$(sed -n '1,12s/^/      /p' "$current")"$'\n'
  elif [[ "$before" != SKIP && "$status" == SKIP ]]; then
    now_skipped=$((now_skipped + 1))
    report+="  NOW SKIPPED  $name"$'\n'
  elif [[ "$before" == FAIL && "$status" == ok ]]; then
    fixed=$((fixed + 1))
    report+="  fixed        $name"$'\n'
  elif [[ "$status" == FAIL ]]; then
    appeared="$(comm -13 "$baseline/$file.lines" "$current")"
    gone="$(comm -23 "$baseline/$file.lines" "$current")"
    if [[ -n "$appeared" ]]; then
      changed=$((changed + 1))
      report+="  NEW LINES    $name"$'\n'"$(head -12 <<< "$appeared" | sed 's/^/      + /')"$'\n'
    else
      same=$((same + 1))
    fi
    [[ -n "$gone" ]] && report+="  lines gone   $name"$'\n'"$(head -6 <<< "$gone" | sed 's/^/      - /')"$'\n'
  fi
  if [[ "$accept" == 1 ]]; then
    printf '%s\n' "$status" > "$baseline/$file.status"
    mv "$current" "$baseline/$file.lines"
  else
    rm -f "$current"
  fi
done < <(sed -n -E 's/^  (ok|FAIL|SKIP) +[0-9]+s  (.*)$/\1\t\2/p' "$run_output" |
         sed -E 's/ \(cached( failure)?\)$//')

echo "----------------------------------------"
echo "compared with the baseline in $baseline:"
printf '%s' "$report"
echo "  $new_failures new failures, $changed failing checks with new lines, $now_skipped now skipped, $fixed fixed," \
     "$same failing as before, $recorded recorded as baseline"
[[ "$accept" == 1 ]] && echo "  this run is now the baseline"
[[ $((new_failures + changed + now_skipped)) -eq 0 ]]
