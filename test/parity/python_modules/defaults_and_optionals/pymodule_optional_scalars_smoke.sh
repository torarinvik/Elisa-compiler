#!/usr/bin/env bash
# An exported function takes `value: T? = null` for every number, bool and enum, whatever the
# function returns: a caller in Python leaves the argument out, passes None or passes a value.
# An enum has the width that Elisa gives it, a plain one that of an i32, wherever it stands: in a
# parameter, a result, a list, a view or a record.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-optional-scalars.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "pymodule optional scalars smoke FAIL: $1" >&2; exit 1; }

cat >"$WORK/scalars.py" <<'PYTHON'
"""The types that the smoke tries, each with a default value and values that it can hold."""


def signed(bits):
    return ("3", 3, [0, 1, -1, -(2 ** (bits - 1)), 2 ** (bits - 1) - 1])


def unsigned(bits):
    return ("3", 3, [0, 1, 2 ** bits - 1])


# The members of the const enums, and the type each enum is declared `of`.
ENUMS = {"Tiny": ("u8", (2, 200, 201)), "Short": ("i16", (-300, 7, 32767)), "Wide": ("u32", (2, 7, 4000000000)), "Long": ("i64", (-7 << 40, 7, 7 << 40))}
SCALARS = {
    "i8": signed(8), "i16": signed(16), "i32": signed(32), "i64": signed(64), "int": signed(64), "isize": signed(64),
    "u8": unsigned(8), "u16": unsigned(16), "u32": unsigned(32), "u64": unsigned(64), "usize": unsigned(64), "uintptr": unsigned(64),
    "f32": ("1.5", 1.5, [0.0, -2.25, 0.125]), "f64": ("1.5", 1.5, [0.0, 0.1, -1e300]),
    "bool": ("true", True, [True, False]),
    "Color": ("Color.Green", 1, [0, 1, 2]),
    **{name: (f"{name}.Ready", values[1], list(values)) for name, (_, values) in ENUMS.items()},
}
PYTHON
cat >"$WORK/write.py" <<'PYTHON'
"""Write the module: functions that take each scalar as an optional, and each enum in lists,
views and records."""
from scalars import ENUMS, SCALARS

DECLARATIONS = ["""enum Color:
    Red
    Green
    Blue

error Refused:
    Refusal
"""]
DECLARATIONS += [f"const enum {name} of {storage}:\n    Off = {off}\n    Ready = {ready}\n    Last = {last}\n" for name, (storage, (off, ready, last)) in ENUMS.items()]
OPTIONALS = """def given_{type}(before: i64, value: {type}? = null, after: i64 = 7) -> i64:
    before * 100 + after * 10 + (1 if value is given else 0)

def value_{type}(value: {type}? = null) -> {type}:
    given if value is given else {default}

def same_{type}(value: {type}? = null) -> {type}?:
    value

def default_{type}(value: {type}? = {default}) -> {type}?:
    value

def checked_{type}(before: i64, value: {type}? = null) -> i64 error[Refused]:
    raise Refused.Refusal if before < 0
    before * 10 + (1 if value is given else 0)

def last_{type}(a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, first: {type}? = null, second: {type}? = null) -> i64:
    a + (10 if first is given else 0) + (100 if second is second_given else 0)
"""
CONTAINERS = """struct Holds{type}:
    before: u8
    value: {type}
    after: i64

def plain_{type}(value: {type}) -> {type}:
    value

def list_{type}(values: darray[{type}]) -> darray[{type}]:
    values

def numbers_{type}(values: darray[{type}]) -> darray[i64]:
    [value.i64() for value in values]

def view_{type}(values: view[{type}]) -> i64:
    (total + value.i64() for value in values with total: i64 = 0)

def record_{type}(held: Holds{type}) -> Holds{type}:
    held

def field_{type}(held: Holds{type}) -> i64:
    held.value.i64()

def records_{type}(held: darray[Holds{type}]) -> darray[Holds{type}]:
    held

def stack_{type}(a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64, first: {type}, second: {type}) -> darray[i64]:
    [first.i64(), second.i64()]
"""


def functions(text):
    return [line.split("(")[0][4:] for line in text.splitlines() if line.startswith("def ")]


blocks = [OPTIONALS.format(type=name, default=default) for name, (default, _, _) in SCALARS.items()]
blocks += [CONTAINERS.format(type=name) for name in ("Color", *ENUMS)]
exports = "export pymodule optional_scalars:\n" + "".join(f"    fn {name}\n" for block in blocks for name in functions(block))
print("\n".join(DECLARATIONS + blocks + [exports]))
PYTHON
cat >"$WORK/check.py" <<'PYTHON'
from array import array

import optional_scalars as module
from scalars import ENUMS, SCALARS


def same(got, wanted, *what):
    assert got == wanted and type(got) is type(wanted), (*what, got, wanted)


def refused(function, argument):
    try:
        function(argument)
    except (OverflowError, ValueError):
        return
    raise AssertionError((function.__name__, argument, "was taken"))


for name, (_, default, values) in SCALARS.items():
    given, value, unchanged, defaulted, checked, last = (getattr(module, f"{kind}_{name}") for kind in ("given", "value", "same", "default", "checked", "last"))
    same(given(2), 270, "given", name)
    same(given(2, None), 270, "given", name, None)
    same(value(), default, "value", name)
    same(value(None), default, "value", name, None)
    same(unchanged(), None, "same", name)
    same(defaulted(), default, "default", name)
    same(defaulted(None), None, "default", name, None)
    same(checked(4), 40, "checked", name)
    same(last(1, 0, 0, 0, 0, 0, 0), 1, "last", name)
    for example in values:
        same(given(2, example), 271, "given", name, example)
        same(given(2, value=example, after=5), 251, "given", name, example)
        same(value(example), example, "value", name, example)
        same(unchanged(example), example, "same", name, example)
        same(defaulted(example), example, "default", name, example)
        same(checked(4, example), 41, "checked", name, example)
        same(last(1, 0, 0, 0, 0, 0, 0, example), 11, "last", name, example)
        same(last(1, 0, 0, 0, 0, 0, 0, None, example), 101, "last", name, example)
    try:
        checked(-1, values[0])
    except module.ElisaError:
        pass
    else:
        raise AssertionError(f"checked_{name} did not fail")

BUFFERS = {"i32": "i", "u8": "B", "i16": "h", "u32": "I", "i64": "q"}
BEYOND = {"i32": 2 ** 31, "u8": 256, "i16": -(2 ** 15) - 1, "u32": -1, "i64": 2 ** 63}
for name, (storage, values) in {"Color": ("i32", (0, 1, 2)), **ENUMS}.items():
    of = {kind: getattr(module, f"{kind}_{name}") for kind in ("plain", "list", "numbers", "view", "record", "field", "records", "stack")}
    many = [*values, *reversed(values), values[1]]
    records = [{"before": 255, "value": value, "after": -5} for value in many]
    # A list of bytes comes back as `bytes`.
    same(list(of["list"](many)), many, "list", name)
    same(of["numbers"](many), many, "numbers", name)
    same(of["view"](array(BUFFERS[storage], many)), sum(many), "view", name)
    same(of["records"](records), records, "records", name)
    same(of["stack"](0, 0, 0, 0, 0, 0, 0, 0, values[2], values[0]), [values[2], values[0]], "stack", name)
    for record in records[:3]:
        same(of["plain"](record["value"]), record["value"], "plain", name)
        same(of["record"](record), record, "record", name)
        same(of["field"](record), record["value"], "field", name)
    refused(of["plain"], BEYOND[storage])
    refused(getattr(module, f"value_{name}"), BEYOND[storage])
    refused(of["list"], [BEYOND[storage]])
PYTHON
PYTHONDONTWRITEBYTECODE=1 python3 "$WORK/write.py" >"$WORK/optional_scalars.elisa"
bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so -o "$WORK/optional_scalars.so" "$WORK/optional_scalars.elisa" >"$WORK/log" 2>&1 || {
    grep -v 'warning:' "$WORK/log" | head -20 >&2
    fail "the module does not build"
}
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$WORK" python3 "$WORK/check.py" || fail "a value did not arrive as it was passed"

# A const enum that names no type is as wide as its values need, which no C type is.
cat >"$WORK/narrow.elisa" <<'ELISA'
const enum Narrow:
    Off = 2
    Ready = 7

def taken(value: Narrow) -> i64:
    value.i64()

export pymodule narrow:
    fn taken
ELISA
! bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so -o "$WORK/narrow.so" "$WORK/narrow.elisa" >"$WORK/log" 2>&1 || fail "an enum without a C type was exported"
grep -q 'supports scalar.*target `taken`' "$WORK/log" || { cat "$WORK/log" >&2; fail "the refusal does not name the function"; }
echo "pymodule optional scalars smoke OK"
