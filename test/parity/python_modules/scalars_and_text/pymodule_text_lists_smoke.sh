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
    echo "pymodule text-list smoke SKIP (Python 3.14/Homebrew clang/runtime unavailable)"
    exit 0
fi

PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/text_lists.cpython-314-darwin.so" \
    "$ROOT/test/repro/python_modules/lists_and_sets/pymodule_text_lists.elisa" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import weakref
import text_lists

# Preparing the next argument can run Python before the GIL is released.
# Borrowed strings must remain owned even if their source list changes.
class Label(str):
    pass

values = [Label("first")]
owner = weakref.ref(values[0])

def labels():
    values.clear()
    assert owner() is not None
    yield "second"

assert text_lists.combined_count(values, labels()) == 2
assert owner() is None

assert text_lists.count(["one", "to", "three"]) == 3
assert text_lists.count([b"one", "to", b"three"]) == 3
assert text_lists.count(values=[]) == 0
assert text_lists.echo(("a", "b")) == ["a", "b"]
assert text_lists.echo(iter(["å", "東京"])) == ["å", "東京"]
try:
    text_lists.echo(["ok", 42])
except TypeError:
    pass
else:
    raise AssertionError("non-text element accepted")
assert text_lists.echo(["hello", "på", "東京"]) == ["hello", "på", "東京"]
assert text_lists.echo([b"hello", "på", b"\xce\xb1"]) == ["hello", "på", "α"]
assert text_lists.echo_cstr(["hello", "world"]) == ["hello", "world"]
assert text_lists.echo_cstr([b"hello", b"world"]) == ["hello", "world"]
try:
    text_lists.echo_cstr(["ok\x00bad"])
except ValueError:
    pass
else:
    raise AssertionError("cstr list should reject embedded NUL bytes")
try:
    text_lists.count([b"\xff"])
except UnicodeDecodeError:
    pass
else:
    raise AssertionError("string list should reject invalid UTF-8 bytes")
PY

echo "pymodule text-list smoke OK"
