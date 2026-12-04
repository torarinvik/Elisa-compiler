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
    echo "pymodule structured dict-list error payload smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

SOURCE="$ROOT/test/repro/python_modules/error_payloads/pymodule_error_payload_dict_darray_struct.elisa"

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/manifest.json" "$SOURCE" >/dev/null
python3 - "$WORK/manifest.json" <<'PY'
import json
import sys

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
function = manifest["functions"][0]
assert function["parameters"][0]["type"] == "dict[i64,darray[Point]]"
assert function["raises"] == "RowsError"
assert function["payload"] == "dict[i64,darray[Point]]"
PY

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-pyi -o "$WORK/error_payload_dict_darray_struct.pyi" "$SOURCE" >/dev/null
grep -Fq 'class RowsError(ElisaError):' "$WORK/error_payload_dict_darray_struct.pyi"
"$PYTHON_BIN" -m py_compile "$WORK/error_payload_dict_darray_struct.pyi"

PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/error_payload_dict_darray_struct.cpython-314-darwin.so" "$SOURCE" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import error_payload_dict_darray_struct as module

value = {1: [{"x": 3, "label": "a"}, {"x": -2, "label": "β"}]}
try:
    module.fail(value)
except module.RowsError as error:
    assert error.payload == value
    assert error.payload is not value
else:
    raise AssertionError("fail() did not raise RowsError")

print("pymodule structured dictionary-list error payload smoke OK")
PY
