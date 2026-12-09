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
    if ! stage1_report_has_include "$file"; then
        "$RPT" < "$file" 2>&1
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
