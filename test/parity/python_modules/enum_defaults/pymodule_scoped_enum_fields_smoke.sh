#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A record Python fills may hold a const enum written with its module path,
# `Activation::Kind`. The field crosses as the integer the enum is stored as, and
# the path decides which enum that is: `Narrow::Kind` is a u8, so 300 is refused
# there. A parameter of such a type crosses the same way, and a returned record
# gives the integers back. When a module alias is named like a real module, the
# path means the alias's target, as in Elisa-core: `Mode::Kind` is then Other's u8.
# An enum declared in an `extend` of its module crosses the same way, as a field and
# as the elements of a view field.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
SOURCE="$ROOT/test/repro/python_modules/enum_lookup/pymodule_scoped_enum_fields.elisa"
ALIASED_SOURCE="$ROOT/test/repro/python_modules/module_alias_lookup/pymodule_aliased_enum_field.elisa"
EXTENDED_SOURCE="$ROOT/test/repro/python_modules/enum_lookup/pymodule_extended_enum_fields.elisa"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule scoped enum fields smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/layer_models.json" "$SOURCE" >/dev/null
bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/aliased_enum_field.json" "$ALIASED_SOURCE" >/dev/null
"$PYTHON_BIN" - "$WORK/layer_models.json" "$WORK/aliased_enum_field.json" <<'PY'
import json
import sys

def structs_of(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)["structs"]

layer_structs = structs_of(sys.argv[1])
assert layer_structs == [{
    "name": "LayerModel",
    "fields": [
        {"name": "activation", "type": "usize"},
        {"name": "width", "type": "u8"},
        {"name": "scale", "type": "f32"},
    ],
}], layer_structs
aliased_structs = structs_of(sys.argv[2])
assert aliased_structs == [{
    "name": "Setting",
    "fields": [
        {"name": "kind", "type": "u8"},
        {"name": "level", "type": "u8"},
    ],
}], aliased_structs
PY

# The interpreter's own extension suffix, so the module loads whatever its version.
SUFFIX=$("$PYTHON_BIN" -c 'import importlib.machinery; print(importlib.machinery.EXTENSION_SUFFIXES[0])')
PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so -o "$WORK/layer_models$SUFFIX" "$SOURCE" >/dev/null
PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so -o "$WORK/aliased_enum_field$SUFFIX" "$ALIASED_SOURCE" >/dev/null
PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so -o "$WORK/extended_enum_fields$SUFFIX" "$EXTENDED_SOURCE" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
from array import array

import aliased_enum_field
import extended_enum_fields
import layer_models

models = [
    {"activation": 1, "width": 200, "scale": 0.5},
    {"activation": 0, "width": 1, "scale": 0.25},
]
assert layer_models.total(models) == 202.75
assert layer_models.widest(models) == {"activation": 1, "width": 200, "scale": 0.5}
assert layer_models.activation_number(1) == 1
assert layer_models.combined([1], [200]) == 201
try:
    layer_models.combined([1], [300])
except (OverflowError, ValueError):
    pass
else:
    raise AssertionError("scoped enum list lost its u8 element range")

try:
    layer_models.total([{"activation": 0, "width": 300, "scale": 0.0}])
except (OverflowError, ValueError) as exc:
    assert ".width" in str(exc), exc
else:
    raise AssertionError("a width past the u8 Narrow::Kind is stored as was accepted")

assert aliased_enum_field.level_of({"kind": 57, "level": 3}) == 60
try:
    aliased_enum_field.level_of({"kind": 300, "level": 0})
except (OverflowError, ValueError) as exc:
    assert ".kind" in str(exc), exc
else:
    raise AssertionError("a kind past the u8 that the alias `Mode` names was accepted")
assert extended_enum_fields.squares({"first": 1, "kinds": array("q", [0, 1, 1])}) == 3
try:
    extended_enum_fields.squares({"first": 0, "kinds": array("d", [1.0])})
except TypeError as exc:
    assert "kinds" in str(exc), exc
else:
    raise AssertionError("a column of floats was taken as the extended enum's i64 kinds")
print("pymodule scoped enum fields smoke OK")
PY
