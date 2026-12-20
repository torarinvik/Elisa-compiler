#!/usr/bin/env bash
# A catch arm binder named like a parameter or local the caught call reads compiles (it
# used to crash the checker) and means the binder inside its arm only. The fixture checks
# every result itself and exits with the number of the first check that failed.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/error_handling/catch_aliases_and_branches/catch_binder_shadows_name.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-catch-binder-shadows-name.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
for level in -O0 -O2; do
    "$STAGE1" -emit exe "$level" -o "$WORK/probe" "$SOURCE" >/dev/null
    "$WORK/probe" || { echo "catch_binder_shadows_name_smoke FAIL at $level: check $? did not hold" >&2; exit 1; }
done

expect_argument_rejection() {
    local expected="$1"
    cat "$SOURCE" - > "$WORK/rejected.elisa"
    if "$STAGE1" -emit obj -o "$WORK/rejected.o" "$WORK/rejected.elisa" > "$WORK/errors" 2>&1; then
        echo "accepted $expected as u64" >&2
        exit 1
    fi
    grep -Fq "argument 1 to \"keep_number\" expects u64, got $expected" "$WORK/errors" || {
        cat "$WORK/errors" >&2
        exit 1
    }
}

# After the catch the outer Boolean is visible again.
expect_argument_rejection bool <<'ELISA'

def outside(flag: bool) -> u64:
    answer: u64 = catch summed(3):
        flag: keep_number(flag)
        error _: 0
    answer + keep_number(flag)
ELISA

# Inside the error arm the name denotes Fault, even if the outer number fits.
expect_argument_rejection Fault <<'ELISA'

def inside(key: u64) -> u64:
    catch summed(key):
        value: value
        error key: keep_number(key)
ELISA
echo 'catch binder shadows name smoke OK'
