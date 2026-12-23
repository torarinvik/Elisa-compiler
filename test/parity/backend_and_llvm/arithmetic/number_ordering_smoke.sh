#!/usr/bin/env bash
# max, min and clamp of the standard library for every number type, and the type that a type
# parameter takes when arguments of different number types share it. Stage0's library has the
# three for usize only, so the programs check their own answers.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
source "$ROOT/test/parity/shared/self_checking_programs.sh"

run_self_checking_programs "$ROOT"/test/fixtures/backend/number_ordering/*.elisa

# A range whose bound its counter cannot reach ends the program. The number of arguments, the
# program's name among them, chooses the range; 40 says that the range was walked.
for level in 0 2; do
    past="$self_checking_work/past_the_counter"
    bash "$ROOT/scripts/elisac_stage1.sh" -emit exe "-O$level" -o "$past" "$ROOT/test/fixtures/backend/range_bounds/bounds_past_the_counter.elisa" >/dev/null 2>&1
    for arguments in "" "2" "2 3" "2 3 4" "2 3 4 5" "2 3 4 5 6" "2 3 4 5 6 7"; do
        status=0
        # shellcheck disable=SC2086
        ("$past" $arguments) >/dev/null 2>&1 || status=$?
        if [[ "$arguments" == "2 3 4 5 6 7" ]]; then expected=0; else expected=trap; fi
        [[ "$status" == "$expected" || ( "$expected" == trap && "$status" -gt 128 ) ]] || {
            echo "a range past its counter at -O$level, arguments [$arguments]: status $status, expected $expected" >&2
            exit 1
        }
    done
done
echo 'number ordering smoke OK'
