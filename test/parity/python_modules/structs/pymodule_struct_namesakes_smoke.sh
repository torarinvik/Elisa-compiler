#!/usr/bin/env bash
# A Python module knows the structs that its exports reach, and each by the module that the
# export means: a struct of the same name elsewhere is neither in the way nor taken for it.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
export PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
FIXTURES="$ROOT/test/repro/python_modules/structs_and_buffers"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-struct-namesakes.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "pymodule struct namesakes smoke FAIL: $1" >&2; exit 1; }

# emit MODE NAME OUTPUT: what -emit MODE makes of the program NAME
emit() {
    bash "$ROOT/scripts/elisac_stage1.sh" -emit "$1" -o "$WORK/$3" "$FIXTURES/$2.elisa" >"$WORK/log" 2>&1 || {
        grep -v 'warning:' "$WORK/log" | head -20 >&2
        fail "-emit $1 refuses $2"
    }
}

emit pymodule-so pymodule_struct_namesakes struct_namesakes.so
emit pymodule-so pymodule_unreached_namesakes unreached_namesakes.so
emit pymodule-c pymodule_unreached_namesakes unreached.c
! grep -q 'Steps' "$WORK/unreached.c" || fail "a struct that no export reaches is in the module"
emit pymodule pymodule_struct_namesakes namesakes.json

cat >"$WORK/check.py" <<'PYTHON'
import json
import sys

import struct_namesakes as module
import unreached_namesakes

assert unreached_namesakes.counted(3) == 9
assert not hasattr(unreached_namesakes, "Steps")

assert module.by_path({"x": 1, "y": 1.5}) == {"x": 2, "y": 3.0}
assert module.by_module({"count": 1, "name": -7}) == {"count": 2, "name": -14}
assert module.not_an_alias({"m": 1, "n": 2}) == {"m": 2, "n": 1}
assert module.not_an_enum({"q": 1.5, "r": 2}) == {"q": 3.0, "r": 3}
assert module.nested({"deep": 1, "deeper": 2}) == {"deep": 2, "deeper": 1}
assert module.imported({"left": 1, "right": 2}) == 12
assert module.elements([{"a": 2, "b": 3}, {"a": 4, "b": 5}]) == 26
assert module.fields({"before": 1, "held": {"p": 1.5}}) == {"before": 2, "held": {"p": 3.0}}
assert module.aliased({"u": 1, "v": 2}) == {"u": 2, "v": 1}
assert (module.perhaps(False), module.perhaps(True)) == (None, {"x": 6, "y": 2.5})
assert (module.defaulted({}), module.defaulted({"values": [1, 2]})) == (24, 3)
assert module.at_the_top({"first": 1, "second": 2}) == {"first": 2, "second": 1}
assert module.refuse(0) == 0
try:
    module.refuse(3)
except module.ElisaError as error:
    assert error.payload == {"code": 3, "place": 5}, error.payload
else:
    raise AssertionError("refuse did not fail")
try:
    module.by_path({"wrong": True})
except (KeyError, TypeError, ValueError):
    pass
else:
    raise AssertionError("the struct of the other module was taken")

records = json.load(open(sys.argv[1]))["structs"]
owners = {record["name"]: record.get("owner", "") for record in records}
assert len(owners) == len(records) and "Unseen" not in owners.values(), owners
assert (owners["Nested"], owners["Imported"], owners["AtTheTop"]) == ("Seen::Inner", "Lender", ""), owners
PYTHON
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$WORK" "$PYTHON_BIN" "$WORK/check.py" "$WORK/namesakes.json" || fail "the module does not hold the structs that the exports mean"
echo "pymodule struct namesakes smoke OK"
