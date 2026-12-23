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
    echo "pymodule dict-optional-returns smoke SKIP (Python 3.14/Homebrew clang/runtime unavailable)"
    exit 0
fi

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/dict_optional_returns.json" \
    "$ROOT/test/repro/python_modules/dictionaries/pymodule_dict_optional_returns.elisa" >/dev/null
"$PYTHON_BIN" - "$WORK/dict_optional_returns.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    rows = {row["name"]: row for row in json.load(handle)["functions"]}
assert rows["maybe_count"]["parameters"] == [{"name": "values", "type": "dict[i64,i64]"}]
assert rows["maybe_count"]["return"] == "i64?"
assert rows["text_from_dict"]["return"] == "cstr"
assert rows["view_from_dict"]["return"] == "sview"
assert rows["object_from_dict"]["return"] == "py::Object"
assert rows["nullable_text_from_dict"]["return"] == "cstr?"
assert rows["list_from_dict"]["parameters"] == [
    {"name": "values", "type": "dict[i64,i64]"},
    {"name": "items", "type": "darray[i64]"},
]
assert rows["list_from_dict"]["return"] == "darray[i64]"
PY

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-c -o "$WORK/dict_optional_returns.c" \
    "$ROOT/test/repro/python_modules/dictionaries/pymodule_dict_optional_returns.elisa" >/dev/null
"$PYTHON_BIN" - "$WORK/dict_optional_returns.c" <<'PY'
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    source = handle.read()

# The C text of each Python function. One that hands back an object has a second function,
# `..._body`, which makes the native call.
functions = source.split("\nstatic PyObject *elisa_py_")[1:]

for name in ("text_from_dict", "view_from_dict", "object_from_dict", "nullable_text_from_dict", "list_from_dict"):
    native_name = f"elisa_pymodule_dict_optional_returns_{name}("
    callers = [function for function in functions if native_name in function]
    assert len(callers) == 1 and callers[0].startswith(name), name
    body = callers[0]
    native_call = body.index(native_name)
    after_call = body[native_call:]
    cleanup_paths = [line for line in after_call.splitlines() if "arena_free(&arg0_arena);" in line]
    assert cleanup_paths, name
    for cleanup in cleanup_paths:
        assert "if (arg0_materialized)" in cleanup, name
        assert cleanup.index("arg0 = NULL;") < cleanup.index("arena_free(&arg0_arena);"), name
        assert cleanup.index("arena_free(&arg0_arena);") < cleanup.index("Py_XDECREF(elisa_cleanup_owned_arg0);"), name
PY

PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/dict_optional_returns.cpython-314-darwin.so" \
    "$ROOT/test/repro/python_modules/dictionaries/pymodule_dict_optional_returns.elisa" >/dev/null

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import dict_optional_returns

assert dict_optional_returns.maybe_count({}) is None
assert dict_optional_returns.maybe_count({1: 2, 3: 4}) == 2
assert dict_optional_returns.maybe_count(values={9: 1}) == 1
assert dict_optional_returns.text_from_dict({}) == "ok"
assert dict_optional_returns.text_from_dict({1: 2}) == "ok"
assert dict_optional_returns.view_from_dict({}) == "ok"
assert dict_optional_returns.view_from_dict({1: 2}) == "ok"
value = {"payload": True}
assert dict_optional_returns.object_from_dict({}, value) is value
assert dict_optional_returns.object_from_dict({1: 2}, value=value) is value
assert dict_optional_returns.nullable_text_from_dict({}) is None
assert dict_optional_returns.nullable_text_from_dict({1: 2}) == "ok"
assert dict_optional_returns.list_from_dict({}, [1, 2, 3]) == [1, 2, 3]
assert dict_optional_returns.list_from_dict({1: 2}, items=[4, 5]) == [4, 5]
PY

echo "pymodule dict-optional-returns smoke OK"
