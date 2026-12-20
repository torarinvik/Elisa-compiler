#!/usr/bin/env bash
# Exercise the installed public interface with genuine CPython objects.
set -euo pipefail
root="$(cd "$(dirname "$0")/../../../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export PYTHON_BIN="${PYTHON_BIN:-$(command -v python3)}"
suffix="$("$PYTHON_BIN" -c 'import sysconfig; print(sysconfig.get_config_var("EXT_SUFFIX"))')"
cat >"$work/rows.elisa" <<'EOF'
include "std:python_rows.elisa"
export pymodule rows:
    fn copy = PythonRows::copy
    fn matrix = PythonRows::matrix
    fn column = PythonRows::column
EOF
for level in 0 2; do
    bash "$root/scripts/elisac_stage1.sh" -O"$level" -Wnever-leak=strict -fstrict-fp \
        -emit pymodule-so -o "$work/rows$suffix" "$work/rows.elisa"
    PYTHONPATH="$work" "$PYTHON_BIN" - <<'PY'
from array import array
from math import copysign, inf, nan
import rows

class Float(float):
    def __float__(self):
        raise AssertionError("conversion callback")

class Row(tuple):
    def __getitem__(self, index):
        raise AssertionError("index callback")

output = array("d", [0.0] * 4)
valid = [(1.0, -0.0), (3.0, 4.0)]
for matrix in (valid, tuple(valid)):
    assert rows.copy(matrix, 2, output)
    assert output.tolist() == [1.0, 0.0, 3.0, 4.0]
    assert copysign(1, output[1]) == -1
for matrix in ([], None, Row(valid), [valid[0], Row(valid[1])],
               [valid[0], (1.0,)], [[1.0, 2.0], valid[1]]):
    assert not rows.copy(matrix, 2, output)
for item in (None, 0, Float(1), nan, inf, -inf):
    assert not rows.copy([valid[0], (0.0, item)], 2, output)
for width in (0, 1, 3, 2**63):
    assert not rows.copy(valid, width, output)
assert not rows.copy(valid, 2, array("d", [0.0] * 3))
empty = array("d")
assert rows.matrix([(), ()], 2, 0, empty)
assert not rows.matrix([(), ()], 3, 0, empty)
assert not rows.matrix([(), (1.0,)], 2, 0, empty)
assert not rows.matrix([], 0, 0, empty)
assert not rows.matrix(valid, 2**63, 2, output)
assert not rows.matrix(valid, 2, 2**63, output)
assert not rows.matrix(valid, 2, 0, output)
for source in ([1.0, 2.0, 3.0, -0.0], (1.0, 2.0, 3.0, -0.0)):
    assert rows.column(source, output)
    assert output.tolist() == [1.0, 2.0, 3.0, -0.0]
    assert copysign(1, output[-1]) == -1
for source in (None, [0.0], Row(output), list(output) + [1.0]):
    assert not rows.column(source, output)
for item in (None, 0, Float(1), nan, inf, -inf):
    assert not rows.column([0.0, 1.0, 2.0, item], output)
assert not rows.column([], empty)
PY
done
