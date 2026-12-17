#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule struct views smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/struct_views.json" \
    "$ROOT/test/repro/python_modules/object_semantics/pymodule_struct_views.elisa" >/dev/null
python3 - "$WORK/struct_views.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    manifest = json.load(handle)

assert manifest["structs"] == [{
    "name": "ViewBatch",
    "fields": [
        {"name": "values", "type": "view[i64]"},
        {"name": "text", "type": "view[sview]"},
        {"name": "objects", "type": "view[py::Object]"},
        {"name": "bytes", "type": "view[u8]"},
    ],
}]
PY

PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/struct_views.cpython-314-darwin.so" \
    "$ROOT/test/repro/python_modules/object_semantics/pymodule_struct_views.elisa" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import gc

import struct_views

payload = {"kind": "view"}
batch = {"values": [1, 2, 3], "text": ["α", "β"], "objects": [payload, None], "bytes": [65, 66, 67]}
result = struct_views.roundtrip(batch)
assert result["values"] == batch["values"]
assert result["text"] == batch["text"]
assert result["bytes"] == b"ABC"
assert result["objects"][0] is payload
assert struct_views.total(batch) == 6
assert struct_views.roundtrip({"values": [1], "text": [b"\xce\xb1"], "objects": [], "bytes": []})["text"] == ["α"]

class Ephemeral:
    def __init__(self):
        self.reads = []

    def __getattr__(self, name):
        self.reads.append(name)
        values = {"values": [4, 5], "text": ["fresh-text"], "objects": [payload], "bytes": [120, 121]}
        return list(values[name])

source = Ephemeral()
result = struct_views.roundtrip(source)
assert source.reads == list(batch), source.reads
gc.collect()
assert result["values"] == [4, 5]
assert result["text"] == ["fresh-text"]
assert result["objects"][0] is payload
assert result["bytes"] == b"xy"

# A buffer of a view's own numbers is read where it lies, and let go of after the call.
from array import array

numbers = array("q", [1, 2, 3])
borrowed = {"values": numbers, "text": [], "objects": [], "bytes": b"ABC"}
assert struct_views.values_address(borrowed) == numbers.buffer_info()[0]
assert struct_views.values_address(borrowed | {"values": memoryview(numbers)[1:]}) == numbers.buffer_info()[0] + 8
assert struct_views.values_address(borrowed | {"values": array("q")}) == 0
assert struct_views.total(borrowed) == 6
assert struct_views.roundtrip(borrowed)["bytes"] == b"ABC"
numbers.append(4)
assert struct_views.total(borrowed) == 10
# Any other buffer is converted: one of other numbers, and one whose numbers lie apart.
assert struct_views.total(borrowed | {"values": array("i", [5, 6])}) == 11
assert struct_views.total(borrowed | {"values": memoryview(numbers)[::2]}) == 4

for bad, path in ((batch | {"bytes": [256]}, "bytes[0]"), (batch | {"values": ["nope"]}, "values[0]")):
    try:
        struct_views.roundtrip(bad)
    except (TypeError, OverflowError) as error:
        assert f"at path .{path}:" in str(error), error
    else:
        raise AssertionError("invalid view struct accepted")
PY

echo "pymodule struct views smoke OK"
