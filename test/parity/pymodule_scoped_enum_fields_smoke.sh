#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A record Python fills may hold a const enum written with its module path,
# `Activation::Kind`. The field crosses as the integer the enum is stored as, and
# the path decides which enum that is: `Narrow::Kind` is a u8, so 300 is refused
# there. A parameter of such a type crosses the same way, and a returned record
# gives the integers back.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
SOURCE="$ROOT/test/repro/pymodule_scoped_enum_fields.elisa"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule scoped enum fields smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/layer_models.json" "$SOURCE" >/dev/null
"$PYTHON_BIN" - "$WORK/layer_models.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    manifest = json.load(handle)

assert manifest["structs"] == [{
    "name": "LayerModel",
    "fields": [
        {"name": "activation", "type": "usize"},
        {"name": "width", "type": "u8"},
        {"name": "scale", "type": "f32"},
    ],
}], manifest["structs"]
PY

# The interpreter's own extension suffix, so the module loads whatever its version.
SUFFIX=$("$PYTHON_BIN" -c 'import importlib.machinery; print(importlib.machinery.EXTENSION_SUFFIXES[0])')
PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so -o "$WORK/layer_models$SUFFIX" "$SOURCE" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import layer_models

models = [
    {"activation": 1, "width": 200, "scale": 0.5},
    {"activation": 0, "width": 1, "scale": 0.25},
]
assert layer_models.total(models) == 202.75
assert layer_models.widest(models) == {"activation": 1, "width": 200, "scale": 0.5}
assert layer_models.activation_number(1) == 1

try:
    layer_models.total([{"activation": 0, "width": 300, "scale": 0.0}])
except (OverflowError, ValueError) as exc:
    assert ".width" in str(exc), exc
else:
    raise AssertionError("a width past the u8 Narrow::Kind is stored as was accepted")
print("pymodule scoped enum fields smoke OK")
PY
