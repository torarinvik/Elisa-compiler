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
    echo "pymodule struct lists smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/struct_lists.cpython-314-darwin.so" \
    "$ROOT/test/repro/python_modules/lists_and_sets/pymodule_struct_lists.elisa" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import struct_lists
from types import SimpleNamespace

assert struct_lists.shape({"values": [1, 2], "weights": [0.5], "flags": [True, False]}) == 5
assert struct_lists.shape(SimpleNamespace(values=(), weights=(1.0, 2.0), flags=[False])) == 3

packet = dict(sequence=7, delta=-4, active=True, data=b"abc")
assert struct_lists.packet_value(packet) == 6
assert struct_lists.packet_value(dict(reversed(packet.items()))) == 6
assert struct_lists.packet_value(dict(packet, reverse=True)) == -6
assert struct_lists.packet_value(dict(packet, data=b"")) == 3
assert struct_lists.packet_value(dict(packet, data=bytearray(b"xy"))) == 5
assert struct_lists.packet_value(dict(packet, sequence=2**45, active=False)) == 0
assert struct_lists.packet_value(SimpleNamespace(**packet)) == 6

class CustomMapping(dict):
    def __getitem__(self, key):
        return 0 if key == "delta" else super().__getitem__(key)

assert struct_lists.packet_value(CustomMapping(packet)) == 10
class CustomDelta(int):
    pass

assert struct_lists.packet_value(dict(packet, delta=CustomDelta(1))) == 11
assert struct_lists.packet_value(dict(packet, extra=42)) == 6
assert struct_lists.packet_value(dict(packet, sequence=2**45)) == 2**45 - 1
dynamic = {key.encode().decode(): value for key, value in packet.items()}
assert struct_lists.packet_value(dynamic) == 6
for name, invalid in (("sequence", -1), ("sequence", 2**64), ("delta", 2**63),
                      ("active", 1), ("data", None)):
    try:
        struct_lists.packet_value(dict(packet, **{name: invalid}))
    except (OverflowError, TypeError) as error:
        assert error.path == "." + name, error
    else:
        raise AssertionError(f"invalid {name} accepted")

for bad in [
    {"values": [1.5], "weights": [], "flags": []},
    {"values": [1], "weights": [1.0], "flags": [1]},
    {"values": [2**70], "weights": [], "flags": []},
]:
    try:
        struct_lists.shape(bad)
    except (OverflowError, TypeError):
        pass
    else:
        raise AssertionError("invalid struct list element was accepted")

try:
    struct_lists.shape({"values": [2**70], "weights": [], "flags": []})
except OverflowError as exc:
    assert "at path .values[0]:" in str(exc)
    assert exc.function == "shape"
    assert exc.parameter == "batch"
    assert exc.path == ".values[0]"
else:
    raise AssertionError("struct list error did not include field and element paths")

print("pymodule struct lists smoke OK")
PY
