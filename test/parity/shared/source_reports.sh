# shellcheck shell=bash
# The reporter's findings on every compiler and standard library source, for the smokes that
# check a diagnostic never fires on code both compilers accept. Source this after
# build_parse_report.sh, which sets REPO_ROOT and RPT.
#
# One table serves every smoke: build/source_reports.tsv holds, for each source under src/ and
# elisacore_std/, every line the reporter prints for it, as `SOURCE<TAB>LINE`. It is written
# again only when the reporter, a source or the set of sources has changed, and it is published
# by rename, so smokes that find it stale at the same moment each write a whole table.
#
#   source_report_lines [FOLDER...]   the report lines of the sources in the folders (default:
#                                     src and elisacore_std), without sources under _unused
#   source_report_count REGEX         how many of those lines match the extended REGEX
#   source_report_sole_count REGEX    how many source lines carry exactly one diagnostic, and
#                                     that one matches REGEX
#   source_report_parse_errors        `COUNT<TAB>SOURCE` for each source, _unused included,
#                                     whose own text does not parse
: "${REPO_ROOT:?source_reports.sh: REPO_ROOT must be set by the caller}"
: "${RPT:?source_reports.sh: source build_parse_report.sh first}"
source "$REPO_ROOT/test/parity/shared/host_jobs.sh"

SOURCE_REPORTS="${ELISA_SOURCE_REPORTS:-$REPO_ROOT/build/source_reports.tsv}"

source_report_sources() {
    (cd "$REPO_ROOT" && find src elisacore_std -name '*.elisa' | LC_ALL=C sort)
}

# Whether the table on disk answers for the current reporter and sources.
source_reports_fresh() {
    [[ -s "$SOURCE_REPORTS" ]] || return 1
    [[ "$RPT" -nt "$SOURCE_REPORTS" || "${BASH_SOURCE[0]}" -nt "$SOURCE_REPORTS" ]] && return 1
    [[ -z "$(cd "$REPO_ROOT" && find src elisacore_std -name '*.elisa' -newer "$SOURCE_REPORTS" -print -quit)" ]] || return 1
    [[ "$(cut -f1 "$SOURCE_REPORTS" | uniq)" == "$(source_report_sources)" ]]
}

# source_reports_write_share LIST OUTPUT: the table rows of the sources named in LIST. A report
# that does not open with its parse-error count means the reporter itself failed.
source_reports_write_share() {
    local list="$1" output="$2" source report
    while IFS= read -r source; do
        report="$("$RPT" < "$REPO_ROOT/$source" 2>/dev/null)"
        if [[ ! "$report" =~ ^P\ [0-9]+ ]]; then
            echo "source reports: the reporter gave no report for $source" >&2
            return 1
        fi
        awk -v source="$source" '{ print source "\t" $0 }' <<< "$report"
    done < "$list" > "$output"
}

source_reports_build() {
    source_reports_fresh && return 0
    local work jobs share status=0 builds=()
    work="$(mktemp -d "${TMPDIR:-/tmp}/source_reports.XXXXXX")"
    jobs="$(elisa_host_jobs)"
    # Share K holds every jobs-th source from the K-th on. Sorting the joined shares by source
    # restores the order of the list; a stable sort keeps each report's lines in order.
    source_report_sources | awk -v jobs="$jobs" -v work="$work" '{ print > (work "/list." (NR - 1) % jobs) }'
    for share in "$work"/list.*; do
        source_reports_write_share "$share" "$work/rows.${share##*.}" &
        builds+=("$!")
    done
    for share in "${builds[@]}"; do wait "$share" || status=1; done
    if (( status == 0 )); then
        mkdir -p "$(dirname -- "$SOURCE_REPORTS")"
        LC_ALL=C sort -s -t "$(printf '\t')" -k1,1 "$work"/rows.* > "$SOURCE_REPORTS.$$" &&
            mv -f "$SOURCE_REPORTS.$$" "$SOURCE_REPORTS" || status=1
    fi
    rm -rf "$work" "$SOURCE_REPORTS.$$"
    return "$status"
}

source_report_lines() {
    local folders=("$@")
    (( ${#folders[@]} > 0 )) || folders=(src elisacore_std)
    awk -F'\t' -v folders="${folders[*]}" '
        BEGIN { count = split(folders, wanted, " ") }
        $1 ~ /_unused/ { next }
        { for (i = 1; i <= count; i++) if (index($1, wanted[i] "/") == 1) { print substr($0, length($1) + 2); break } }
    ' "$SOURCE_REPORTS"
}

source_report_count() {
    source_report_lines | grep -cE -- "$1" || true
}

source_report_sole_count() {
    awk -F'\t' -v wanted="$1" '
        $1 ~ /_unused/ { next }
        $2 ~ /^  L[0-9]+ / {
            split($2, words, " ")
            line = $1 SUBSEP words[1]
            diagnostics[line]++
            if ($2 ~ wanted) matched[line] = 1
        }
        END { for (line in matched) if (diagnostics[line] == 1) total++; print total + 0 }
    ' "$SOURCE_REPORTS"
}

source_report_parse_errors() {
    awk -F'\t' '$1 != previous { previous = $1; split($2, words, " "); if (words[2] != 0) print words[2] "\t" $1 }' "$SOURCE_REPORTS"
}

source_reports_build || { echo "source reports: could not report on the compiler sources" >&2; exit 1; }
