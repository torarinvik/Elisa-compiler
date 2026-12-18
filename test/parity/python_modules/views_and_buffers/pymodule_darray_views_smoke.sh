#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule darray views smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/darray_views.json" \
    "$ROOT/test/repro/python_modules/lists_and_sets/pymodule_darray_views.elisa" >/dev/null

PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/darray_views.cpython-314-darwin.so" \
    "$ROOT/test/repro/python_modules/lists_and_sets/pymodule_darray_views.elisa" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
from array import array
import darray_views

class CustomRow(array):
    def __iter__(self):
        yield 7.5

scratch = array("f", [1, 2])

def following():
    scratch.append(3)
    scratch[0] = 9
    yield 4

rows = [scratch, following(), scratch, array("f"), CustomRow("f", [0])]
assert darray_views.roundtrip_f32(rows) == [[1, 2], [4], [9, 2, 3], [], [7.5]]
rows = [memoryview(scratch)[::2], array("d", [1.5]), memoryview(scratch)]
assert darray_views.roundtrip_f32(rows) == [[9, 3], [1.5], [9, 2, 3]]
assert darray_views.roundtrip_i64([array("q", [-2**63, 2**63 - 1])]) == [[-2**63, 2**63 - 1]]

rows = [b"", bytearray([0, 255]), memoryview(b"abc"), [17]]
assert list(map(bytes, darray_views.roundtrip_bytes(rows))) == [b"", bytes([0, 255]), b"abc", bytes([17])]

assert darray_views.roundtrip_i64([[1, 2], [], [-3]]) == [[1, 2], [], [-3]]
assert darray_views.roundtrip_i64([(4, 5)]) == [[4, 5]]
assert darray_views.roundtrip_text([["a", "β"], [], [b"bytes"]]) == [["a", "β"], [], ["bytes"]]
assert darray_views.roundtrip_optional([[1, None, -2], []]) == [[1, None, -2], []]

marker = object()
result = darray_views.roundtrip_objects([[marker, None], []])
assert result[0][0] is marker
assert result[0][1] is None
assert result[1] == []

points = [[{"x": 1}, {"x": -2}], []]
assert darray_views.roundtrip_points(points) == points

for fn, value in (
    (darray_views.roundtrip_i64, [[1, 2**80]]),
    (darray_views.roundtrip_optional, [[2**80]]),
    (darray_views.roundtrip_text, [[None]]),
    (darray_views.roundtrip_points, [[{"x": "bad"}]]),
):
    try:
        fn(value)
    except (TypeError, OverflowError, ValueError):
        pass
    else:
        raise AssertionError("invalid darray view boundary accepted")

print("pymodule darray views smoke OK")
PY
