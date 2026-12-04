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
    echo "pymodule optional-sview smoke SKIP (Python 3.14/Homebrew clang/runtime unavailable)"
    exit 0
fi

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/optional_sview.json" \
    "$ROOT/test/repro/python_modules/object_semantics/pymodule_optional_sview_probe.elisa" >/dev/null
"$PYTHON_BIN" - "$WORK/optional_sview.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    manifest = json.load(handle)
row = manifest["functions"][0]
assert row["parameters"] == [{"name": "value", "type": "sview?", "default": "None"}]
assert row["return"] == "sview?"
PY

SUFFIX="$("$PYTHON_BIN" -c 'import sysconfig; print(sysconfig.get_config_var("EXT_SUFFIX"))')"
PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/optional_sview_probe$SUFFIX" \
    "$ROOT/test/repro/python_modules/object_semantics/pymodule_optional_sview_probe.elisa" >/dev/null

cd "$WORK"
PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import inspect
import optional_sview_probe

assert optional_sview_probe.maybe_text() is None
assert optional_sview_probe.maybe_text(None) is None
value = "hello\x00på\x00東京"
assert optional_sview_probe.maybe_text(value) == value
assert optional_sview_probe.maybe_text(b"bytes\x00ok") == "bytes\x00ok"
for value in ("", b"", "på東京", "på東京".encode()):
    assert optional_sview_probe.maybe_text(value) == (value.decode() if isinstance(value, bytes) else value)
for value, error in ((b"\xff", UnicodeDecodeError), ("\ud800", UnicodeEncodeError),
                     (object(), TypeError), (bytearray(b"text"), TypeError)):
    try:
        optional_sview_probe.maybe_text(value)
    except error as exc:
        assert exc.parameter == "value"
    else:
        raise AssertionError("invalid nullable text accepted")
assert str(inspect.signature(optional_sview_probe.maybe_text)) == "(value=None)"
try:
    optional_sview_probe.maybe_text(b"\xff")
except UnicodeDecodeError:
    pass
else:
    raise AssertionError("optional sview should reject invalid UTF-8 bytes")
PY

echo "pymodule optional-sview smoke OK"
