# shellcheck shell=bash
# The stage1 diagnostics of one fixture, in parse_report's form (`P n`, `D n`, `  L<line> msg`).
# parse_report reads one source on stdin and cannot follow includes, so a fixture that includes
# a file (a concurrency fixture includes the runtime through `std:`) is checked by the driver
# instead, and only the fixture's own diagnostics are kept.
# Sourced after build_parse_report.sh, which sets RPT and STAGE1_BIN.
# A check may report on hundreds of fixtures, so the test for an include reads the fixture
# without starting a process.
stage1_report_has_include() { # <fixture>
    local text=""
    IFS= read -r -d '' text < "$1"
    [[ $'\n'"$text" == *$'\n''include '* ]]
}
stage1_report() {
    local file="$1" name rows
    if [[ -n "${STAGE1_REPORTS_AHEAD:-}" ]] && stage1_report_kept "$file" && [[ -f "$REPLY" ]]; then
        printf '%s' "$(< "$REPLY")"
        return 0
    fi
    if ! stage1_report_has_include "$file"; then
        ELISA_REPORT_PATH="$file" "$RPT" < "$file" 2>&1
        return 0
    fi
    name="$(basename -- "$file")"
    rows="$("$STAGE1_BIN" -emit check "$file" 2>&1 >/dev/null \
        | grep -aF "/$name:" \
        | sed -E 's/^.*\.elisa:([0-9]+)(:[0-9]+(-[0-9]+(:[0-9]+)?)?)?:[[:space:]]*/  L\1 /' || true)"
    echo "P 0"
    echo "D $(grep -c '^  L' <<< "$rows" || true)"
    [[ -n "$rows" ]] && printf '%s\n' "$rows"
    return 0
}

# A check that reads the reports of many fixtures one after another can have them made ahead,
# on the host's jobs: `stage1_reports_ahead FOLDER FIXTURE...` keeps each report in FOLDER, and
# stage1_report then reads a kept report instead of running the reporter. REPO_ROOT and
# ELISA_JOBS are the caller's.
# stage1_report_kept FIXTURE: sets REPLY to the file that holds FIXTURE's kept report, its path
# below REPO_ROOT with each / as %; fails for a path too long to name a file.
stage1_report_kept() {
    local name="${1#"$REPO_ROOT"/}"
    name="${name//\//%}"
    (( ${#name} <= 240 )) || return 1
    REPLY="$STAGE1_REPORTS_AHEAD/$name"
}
stage1_report_keep() { # <fixture>: one fixture's report, published whole
    stage1_report_kept "$1" || return 0
    local kept="$REPLY"
    STAGE1_REPORTS_AHEAD="" stage1_report "$1" > "$kept.partial" && mv "$kept.partial" "$kept"
}
stage1_reports_ahead() { # <folder> <fixture>...
    local folder="$1"
    shift
    export STAGE1_REPORTS_AHEAD="$folder" RPT STAGE1_BIN REPO_ROOT
    export -f stage1_report stage1_report_has_include stage1_report_kept stage1_report_keep
    # Sixteen fixtures to a shell, so starting shells does not cost more than the reports.
    (( $# == 0 )) || printf '%s\0' "$@" | xargs -0 -P "${ELISA_JOBS:-2}" -n 16 \
        bash -c 'for fixture in "$@"; do stage1_report_keep "$fixture"; done' stage1_report_keep
}
