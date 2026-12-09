#!/usr/bin/env bash
# gate-reporter: none
# Check Stage1's text reports (`-emit ast`, `doc`, `fmt`, `iface`, `header`, `lowered`,
# `progress` and `unsafe`) and the result `-emit interpret` prints for `main` against
# reviewed expected outputs kept in this repository.
#
# The cases live in test/fixtures/emit_reports/ (see its README). Each one is a file
#
#     expected/MODE/NAME.txt       what `-emit MODE` must print for the program NAME.elisa
#
# and the program is the one file called NAME.elisa under test/fixtures or test/repro:
# the reports' own programs are in test/fixtures/emit_reports/programs, and a mode that
# needs a feature those lack names a regression program instead. Each mode checks only
# the programs it has an expected output for. Programs are compiled from the repository
# root with their repository-relative paths, and the repository root is dropped from any
# absolute path a report prints, so every report reads the same in every checkout.
#
#     emit_report_expected_smoke.sh             check every case
#     emit_report_expected_smoke.sh doc fmt     check the cases of the named modes only
#     emit_report_expected_smoke.sh --update    write Stage1's current output as expected
#
# After --update, read `git diff test/fixtures/emit_reports` before committing it: the
# expected files are the specification, so each change in them must be one you meant.
set -uo pipefail
shopt -s nullglob

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
bash "$REPO_ROOT/scripts/assert_stage1_fresh.sh" >/dev/null || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}"
CASES="test/fixtures/emit_reports"

update=0
modes=()
for argument in "$@"; do
    case "$argument" in
        --update) update=1 ;;
        *) modes+=("$argument") ;;
    esac
done
if [ "${#modes[@]}" -eq 0 ]; then
    for mode_folder in "$REPO_ROOT/$CASES"/expected/*/; do
        modes+=("$(basename "$mode_folder")")
    done
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
cd "$REPO_ROOT" || exit 1

# emit MODE PROGRAM OUTPUT: Stage1's report on stdout, with its exit status. A report is
# text the compiler writes without building anything, so the binary runs directly;
# `interpret` builds and runs the program, so it goes through the wrapper that sets up
# linking and guards memory.
emit() {
    if [ "$1" = interpret ]; then
        bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit interpret -o /dev/null "$2" \
            </dev/null >"$3.raw" 2>"$3.err"
    else
        ELISA_STAGE1_ROOT="$REPO_ROOT" ELISA_STAGE1_SELF="$STAGE1" \
            "$STAGE1" -emit "$1" "$2" </dev/null >"$3.raw" 2>"$3.err"
    fi
    local status=$?
    # Some reports name files by absolute path; the repository root is dropped from them.
    # A generated arena is named after its position in the whole input, which counts the
    # path's characters too, so its number is masked.
    REPO_ROOT="$REPO_ROOT" perl -pe 's/\Q$ENV{REPO_ROOT}\E\///g; s/\b__auto_\d+\b/__auto_N/g' "$3.raw" >"$3"
    return "$status"
}

# program_for NAME: the one program called NAME.elisa under test/fixtures or test/repro.
program_for() {
    local found
    found="$(find test/fixtures test/repro -name "$1.elisa" -type f)"
    [ -n "$found" ] && [ "$(printf '%s\n' "$found" | wc -l)" -eq 1 ] && printf '%s\n' "$found"
}

passed=0
failed=0
for mode in "${modes[@]}"; do
    expected_files=("$CASES/expected/$mode"/*.txt)
    if [ "${#expected_files[@]}" -eq 0 ]; then
        echo "  FAIL $mode: no expected outputs in $CASES/expected/$mode" >&2
        failed=$((failed + 1))
        continue
    fi
    for expected in "${expected_files[@]}"; do
        name="$(basename "$expected" .txt)"
        case_name="$mode/$name"
        program="$(program_for "$name")"
        if [ -z "$program" ]; then
            echo "  FAIL $case_name: no single program $name.elisa under test/fixtures or test/repro" >&2
            failed=$((failed + 1))
            continue
        fi
        actual="$WORK/$mode.$name"
        if ! emit "$mode" "$program" "$actual"; then
            echo "  FAIL $case_name: stage1 -emit $mode failed" >&2
            sed 's/^/    /' "$actual.err" | head -5 >&2
            failed=$((failed + 1))
            continue
        fi
        if [ "$update" -eq 1 ]; then
            cp "$actual" "$expected"
        elif ! cmp -s "$expected" "$actual"; then
            echo "  FAIL $case_name: output differs from $expected" >&2
            diff "$expected" "$actual" | head -12 | sed 's/^/    /' >&2
            failed=$((failed + 1))
            continue
        fi
        passed=$((passed + 1))
    done
done

if [ "$update" -eq 1 ]; then
    echo "emit report expected outputs written for ${modes[*]}: $passed cases; review git diff $CASES"
    [ "$failed" -eq 0 ]
    exit
fi
if [ "$failed" -ne 0 ]; then
    echo "emit report expected outputs FAILED: $failed of $((passed + failed)) cases"
    exit 1
fi
echo "emit report expected outputs OK: $passed cases (${modes[*]})"
