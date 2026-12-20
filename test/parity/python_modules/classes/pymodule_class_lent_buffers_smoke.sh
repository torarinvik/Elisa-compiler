#!/usr/bin/env bash
# Buffers lent from exported classes: a `@python_lend` function hands Python a `memoryview` of a
# view field in the value's own region. Python and Elisa then read and write the same memory,
# the view keeps the object alive, and the value cannot be given away while a buffer is lent.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule class lent buffers smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

FIXTURE="$ROOT/test/repro/python_modules/owned_classes/pymodule_class_lent_buffers.elisa"
bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/lending.json" "$FIXTURE" >/dev/null
python3 - "$WORK/lending.json" <<'PY'
import json
import sys

functions = {function["name"]: function for function in json.load(open(sys.argv[1], encoding="utf-8"))["functions"]}
assert functions["samples"]["return_buffer"] == "memoryview" and functions["peek"]["return_buffer"] == "memoryview"
assert "return_buffer" not in functions["total"]
PY

PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so -o "$WORK/lending.cpython-314-darwin.so" "$FIXTURE" >/dev/null
grep -Fq "def samples(signal: Signal) -> memoryview: ..." "$WORK/lending.pyi"

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import gc
import sys

import lending

signal = lending.signal(8)
samples = lending.samples(signal)
assert type(samples) is memoryview and samples.format == "f" and samples.itemsize == 4
assert samples.shape == (8,) and not samples.readonly and samples.tolist() == [0.0] * 8

# Python writes the native memory itself, and a native write shows in the same view.
samples[0] = 1.5
samples[7] = 2.5
assert lending.total(signal) == 4.0
lending.scale(signal, 2.0)
assert samples[0] == 3.0 and samples[7] == 5.0

# Two lends of one field are the same memory.
again = lending.samples(signal)
again[1] = 1.0
assert samples[1] == 1.0

marks = lending.peek(signal)
assert marks.format == "q" and marks.readonly and marks.tolist() == [1] * 8
try:
    marks[0] = 5
except TypeError:
    pass
else:
    raise AssertionError("a read-only lend was written")

# The value cannot leave its object while a buffer is lent.
try:
    lending.close(signal)
except RuntimeError as error:
    assert "cannot give its value away while Python holds its buffers" in str(error), error
else:
    raise AssertionError("a lent value was moved out")
assert samples[0] == 3.0

# Each lend holds one reference to the object, whatever views Python cuts from it, and
# gives it back when its last view goes. The memory outlives the last name for the object.
held = sys.getrefcount(signal)
sliced = samples[2:4]
assert sys.getrefcount(signal) == held
del again
gc.collect()
assert sys.getrefcount(signal) == held - 1
del signal
gc.collect()
assert samples[7] == 5.0 and marks[3] == 1 and sliced.tolist() == [0.0, 0.0]
del samples, marks, sliced
gc.collect()

# Once every view is released the value may be given away.
other = lending.signal(2)
view = lending.samples(other)
view.release()
del view
gc.collect()
lending.close(other)
try:
    lending.samples(other)
except ValueError:
    pass
else:
    raise AssertionError("an empty object lent a buffer")

empty = lending.signal(0)
nothing = lending.samples(empty)
assert len(nothing) == 0 and nothing.tolist() == []
PY

echo "pymodule class lent buffers OK"
