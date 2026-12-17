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
    echo "pymodule bytes smoke SKIP (Python 3.14/Homebrew clang/runtime unavailable)"
    exit 0
fi

PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/bytesprobe.cpython-314-darwin.so" \
    "$ROOT/test/repro/python_modules/structs_and_buffers/pymodule_bytes_probe.elisa" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import bytesprobe

class CustomBytes(bytes):
    def __iter__(self):
        return iter([3, 2, 1])

for data in (b"", bytes(range(256)), b"\0" * 4096, bytearray(b"abc"), [0, 255]):
    assert bytesprobe.field_echo({"data": data}) == bytes(data)
assert bytesprobe.field_echo({"data": CustomBytes(b"abc")}) == bytes([3, 2, 1])
try:
    bytesprobe.field_echo({"data": [256]})
except OverflowError:
    pass
else:
    raise AssertionError("byte field accepted an out-of-range element")

assert bytesprobe.count(b"abc\x00xyz") == 7
assert bytesprobe.echo(b"abc\x00xyz") == b"abc\x00xyz"
assert bytesprobe.echo(b"") == b""
assert bytesprobe.count(bytearray(b"mutable")) == 7
assert bytesprobe.echo(bytearray(b"mutable")) == b"mutable"
assert bytesprobe.echo(memoryview(b"view")) == b"view"
assert bytesprobe.pair_count(bytearray(b"left"), memoryview(b"right")) == 9
try:
    bytesprobe.count("abc")
except TypeError:
    pass
else:
    raise AssertionError("darray[u8] should require bytes")
PY

echo "pymodule bytes smoke OK"
