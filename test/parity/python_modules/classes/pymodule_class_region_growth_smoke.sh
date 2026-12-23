#!/usr/bin/env bash
# What exported functions leave in a class value stays there for the calls after them: a
# container that grows, a new container stored in a field, and two values grown by one call.
# What such a call gives back, a record or a view of what it built, reaches Python whole.
# Freed memory is overwritten, so a value left in the memory of one call is not found again.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule class region growth smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

FIXTURE="$ROOT/test/repro/python_modules/owned_classes/pymodule_class_region_growth.elisa"
PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so -o "$WORK/region_growth.cpython-314-darwin.so" "$FIXTURE" >/dev/null

MallocScribble=1 MallocPreScribble=1 MALLOC_PERTURB_=165 PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import region_growth

tables = [region_growth.table() for _ in range(20)]
for round_number in range(1, 301):
    for table in tables:
        assert region_growth.append(table, 2000) == round_number
for table in tables:
    region_growth.replace(table, 1000)
assert [region_growth.row_total(table) for table in tables] == [499500] * 20
assert [region_growth.value_total(table) for table in tables] == [0] * 20

first, second = region_growth.table(), region_growth.table()
for _ in range(5):
    region_growth.append_both(first, second, 1000)
assert region_growth.value_total(first) == region_growth.value_total(second) == 5 * 499500
del first
assert region_growth.value_total(second) == 5 * 499500

# Records and views that a call builds beside the value it changes.
table = region_growth.table()
for round_number in range(1, 101):
    assert region_growth.sizes(table, 2000) == {"count": round_number, "total": 0}
assert region_growth.sizes_if_any(table, 0) is None
assert region_growth.sizes_if_any(table, 2000) == {"count": 101, "total": 0}
squares = [index * index for index in range(3000)]
for _ in range(20):
    assert list(region_growth.squares(table, 3000)) == squares
    assert list(region_growth.shown(table, 3000)["values"]) == squares
PY

echo "pymodule class region growth OK"
