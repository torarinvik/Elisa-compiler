#!/usr/bin/env bash
# Classes that keep Python's buffers: a struct with a region parameter holds views of the arrays
# its constructor was given. The object keeps those buffers until Python collects it or its value
# is given away, so the arrays cannot be resized meanwhile, both sides see each other's writes,
# and a later call refuses a buffer that shares memory with a kept one where either is written.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule class kept buffers smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

FIXTURE="$ROOT/test/repro/python_modules/owned_classes/pymodule_class_kept_buffers.elisa"
PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -Wnever-leak=strict -emit pymodule-so -o "$WORK/keeping.cpython-314-darwin.so" "$FIXTURE" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import gc
import sys
from array import array

import keeping


def floats(*values):
    return array("f", values)


def refused(error, call, *arguments):
    try:
        call(*arguments)
    except error as raised:
        return str(raised)
    raise AssertionError(f"{call.__name__} was not refused")


weights, inputs = floats(1.0, 1.0, 1.0, 1.0), floats(2.0, 3.0)
first = {"weights": floats(0.0, 0.0), "bias": floats(1.0, 2.0)}
layers = [{"weights": floats(0.0), "bias": floats(5.0)}, {"weights": floats(0.0, 0.0), "bias": floats(7.0, 8.0)}]
bound = keeping.bind(weights, inputs, first, layers, 0.5)

# Elisa writes Python's own memory, and reads what Python writes there afterwards.
assert keeping.step(bound, 2.0) == 14.0 and weights.tolist() == [3.0, 4.0, 3.0, 4.0]
inputs[0] = 10.0
weights[3] = 0.0
assert keeping.step(bound, 2.0) == 36.0 and weights.tolist() == [13.0, 7.0, 13.0, 3.0]
assert keeping.step_layers(bound) == 23.0
assert first["weights"].tolist() == [1.0, 2.0] and layers[1]["weights"].tolist() == [7.0, 8.0]

# What a function builds in the object's region outlives the call that built it.
assert keeping.recall(bound) == 5.0
assert keeping.remember(bound, 5000) == 5002 and keeping.recall(bound) == 5.0 + 4999 * 5000 / 2
gc.collect()
assert keeping.recall(bound) == 5.0 + 4999 * 5000 / 2

# A kept array cannot be resized: its buffer is exported for as long as the object lives.
for kept in (weights, inputs, first["weights"], layers[0]["bias"]):
    assert "export" in refused(BufferError, kept.append, 1.0)

# The object, not the caller, keeps the arrays alive.
held = sys.getrefcount(inputs)
del layers, first
gc.collect()
assert keeping.step_layers(bound) == 46.0

# A buffer of a later call may be read beside a kept one, and written where it is its own.
assert keeping.dot(bound, floats(1.0, 0.0, 0.0, 0.0)) == 13.0
assert keeping.dot(bound, inputs) == (13.0 * 10.0 + 7.0 * 3.0) + (13.0 * 10.0 + 3.0 * 3.0)
out = floats(0.0, 0.0)
assert keeping.fill(bound, out) == 13.0 and out.tolist() == [10.0, 3.0]
# The kept weights are written, so no buffer of a call may share them; the kept inputs are only
# read, so a call may read them but not write them.
message = refused(ValueError, keeping.dot, bound, weights)
assert "shares memory with a buffer that argument 'bound' keeps" in message and "'other'" in message
assert "keeps" in refused(ValueError, keeping.dot, bound, memoryview(weights)[1:3])
assert "keeps" in refused(ValueError, keeping.fill, bound, inputs)
assert weights.tolist() == [13.0, 7.0, 13.0, 3.0] and inputs.tolist() == [10.0, 3.0]
# A refused call gives its access back.
assert keeping.step(bound, 0.0) == 36.0

# The result keeps memory, so a sequence that would be copied cannot stand for a buffer.
assert "result keeps this memory" in refused(TypeError, keeping.bind, floats(1.0), [2.0, 3.0], {"weights": floats(0.0), "bias": floats(1.0)}, [], 1.0)
assert "result keeps this memory" in refused(TypeError, keeping.bind, floats(1.0), floats(2.0), {"weights": floats(0.0), "bias": [1.0]}, [], 1.0)
assert "writable" in refused(TypeError, keeping.bind, [1.0], floats(2.0), {"weights": floats(0.0), "bias": floats(1.0)}, [], 1.0)
# Two arguments of the constructor may not share written memory either.
shared = floats(1.0, 2.0)
assert "shares memory" in refused(ValueError, keeping.bind, shared, shared, {"weights": floats(0.0), "bias": floats(1.0)}, [], 1.0)
shared.append(3.0)  # a refused constructor keeps nothing

# Collecting the object releases every buffer.
del bound
gc.collect()
assert sys.getrefcount(inputs) == held - 1
weights.append(1.0)
inputs.append(1.0)

# Giving the value away releases them at once, while the object still exists.
again = keeping.bind(weights, inputs, {"weights": floats(0.0), "bias": floats(1.0)}, [], 1.0)
assert "export" in refused(BufferError, weights.append, 1.0)
keeping.close(again)
weights.append(1.0)
assert "no longer holds its value" in refused(ValueError, keeping.step, again, 1.0)

# An empty buffer has no memory to share.
empty = keeping.bind(floats(), floats(), {"weights": floats(), "bias": floats()}, [], 1.0)
assert keeping.step(empty, 1.0) == 0.0 and keeping.dot(empty, floats()) == 0.0
PY

echo "pymodule class kept buffers smoke OK"
