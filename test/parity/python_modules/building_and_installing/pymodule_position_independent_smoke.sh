#!/usr/bin/env bash
# An extension module is a shared library, so `-emit pymodule-so` must emit
# position-independent code without being asked. A module that includes the
# concurrency runtime carries constants a static relocation model cannot link.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

{
    for unit in elisacore_runtime_concurrency elisacore_runtime_prelude collections elisacore_runtime_strings; do
        printf 'include "std:%s.elisa"\n' "$unit"
    done
    cat <<'ELISA'
def double(value: i64) -> i64:
    value * 2

def sum_of_doubles(count: i64) -> i64:
    can Parallel:
        nursery workers(2):
            for index in 0..<count:
                submit double(index)
    for index in 0..<count |total: i64 = 0| -> total:
        total <- total + double(index)

export pymodule position_independent:
    fn sum_of_doubles = sum_of_doubles
ELISA
} >"$WORK/position_independent.elisa"

env -u ELISA_STAGE1_PIC bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/position_independent.so" "$WORK/position_independent.elisa" >"$WORK/build.log" 2>&1 || {
    cat "$WORK/build.log" >&2
    echo "pymodule position independent smoke FAIL: the extension module did not link" >&2
    exit 1
}
PYTHONPATH="$WORK" python3 -c 'import position_independent as module; assert module.sum_of_doubles(5) == 20'
echo "pymodule position independent smoke OK"
