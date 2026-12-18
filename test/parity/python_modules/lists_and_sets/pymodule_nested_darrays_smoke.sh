#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PYTHON_BIN="${PYTHON_BIN:-python3}"

if ! "$PYTHON_BIN" -c 'import sysconfig; raise SystemExit(0 if sysconfig.get_config_var("EXT_SUFFIX") else 1)' >/dev/null 2>&1; then
    echo "pymodule nested darrays smoke SKIP (Python extension toolchain unavailable)"
    exit 0
fi

SOURCE="$ROOT/test/repro/python_modules/lists_and_sets/pymodule_nested_darrays.elisa"
bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/nested_darrays.json" "$SOURCE" >/dev/null
"$PYTHON_BIN" - "$WORK/nested_darrays.json" <<'PY'
import json, sys
manifest = json.load(open(sys.argv[1], encoding="utf-8"))
rows = {row["name"]: row for row in manifest["functions"]}
assert rows["roundtrip"]["parameters"] == [{"name": "values", "type": "darray[darray[i64]]"}]
assert rows["roundtrip"]["return"] == "darray[darray[i64]]"
assert rows["roundtrip_isize"]["parameters"] == [{"name": "values", "type": "darray[darray[isize]]"}]
assert rows["roundtrip_usize"]["parameters"] == [{"name": "values", "type": "darray[darray[usize]]"}]
assert rows["roundtrip_uintptr"]["parameters"] == [{"name": "values", "type": "darray[darray[uintptr]]"}]
assert rows["roundtrip_optional_isize"]["parameters"] == [{"name": "values", "type": "darray[darray[isize?]]"}]
assert rows["roundtrip_optional_uintptr"]["parameters"] == [{"name": "values", "type": "darray[darray[uintptr?]]"}]
assert rows["roundtrip_optional_isize"]["return"] == "darray[darray[isize?]]"
assert rows["roundtrip_optional_isize_scalar"]["parameters"] == [{"name": "value", "type": "isize?", "default": "None"}]
assert rows["roundtrip_optional_uintptr_scalar"]["parameters"] == [{"name": "value", "type": "uintptr?", "default": "None"}]
assert rows["echo_u8"]["parameters"] == [{"name": "value", "type": "u8"}]
assert rows["echo_u8_after_default"]["parameters"] == [
    {"name": "prior", "type": "darray[i64]", "default": "[7]"},
    {"name": "value", "type": "u8", "default": "0"},
]
assert rows["echo_u64"]["parameters"] == [{"name": "value", "type": "u64"}]
assert rows["echo_usize"]["parameters"] == [{"name": "value", "type": "usize"}]
assert rows["echo_uintptr"]["parameters"] == [{"name": "value", "type": "uintptr"}]
assert rows["echo_uintptr_and_i64"]["parameters"] == [
    {"name": "value", "type": "uintptr"},
    {"name": "count", "type": "i64"},
]
assert rows["optional_uintptr_defaults"]["parameters"] == [
    {"name": "prior", "type": "u64?", "default": "7"},
    {"name": "value", "type": "uintptr?", "default": "0"},
]
assert rows["count"]["return"] == "i64"
assert rows["roundtrip_deep"]["parameters"] == [{"name": "values", "type": "darray[darray[darray[darray[i64]]]]"}]
assert rows["roundtrip_deep"]["return"] == "darray[darray[darray[darray[i64]]]]"
assert rows["roundtrip_points"]["parameters"] == [{"name": "values", "type": "darray[darray[Point]]"}]
assert rows["roundtrip_points"]["return"] == "darray[darray[Point]]"
assert rows["roundtrip_points_deep"]["parameters"] == [{"name": "values", "type": "darray[darray[darray[Point]]]"}]
assert rows["roundtrip_points_deep"]["return"] == "darray[darray[darray[Point]]]"
PY

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-pyi -o "$WORK/nested_darrays.pyi" "$SOURCE" >/dev/null
grep -Fq 'def roundtrip(values: Sequence[Sequence[int]]) -> list[list[int]]: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def roundtrip_isize(values: Sequence[Sequence[int]]) -> list[list[int]]: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def roundtrip_usize(values: Sequence[Sequence[int]]) -> list[list[int]]: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def roundtrip_uintptr(values: Sequence[Sequence[int]]) -> list[list[int]]: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def roundtrip_optional_isize(values: Sequence[Sequence[int | None]]) -> list[list[int | None]]: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def roundtrip_optional_uintptr(values: Sequence[Sequence[int | None]]) -> list[list[int | None]]: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def roundtrip_optional_isize_scalar(value: int | None = None) -> int | None: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def roundtrip_optional_uintptr_scalar(value: int | None = None) -> int | None: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def echo_u8(value: int) -> int: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def echo_u8_after_default(prior: Sequence[int] = [7], value: int = 0) -> int: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def echo_u64(value: int) -> int: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def echo_usize(value: int) -> int: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def echo_uintptr(value: int) -> int: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def roundtrip_deep(values: Sequence[Sequence[Sequence[Sequence[int]]]]) -> list[list[list[list[int]]]]: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def roundtrip_points(values: Sequence[Sequence[Point | PointInput]]) -> list[list[Point]]: ...' "$WORK/nested_darrays.pyi"
grep -Fq 'def roundtrip_points_deep(values: Sequence[Sequence[Sequence[Point | PointInput]]]) -> list[list[list[Point]]]: ...' "$WORK/nested_darrays.pyi"
"$PYTHON_BIN" -m py_compile "$WORK/nested_darrays.pyi"

# The recursive input helper takes a protective reference because its nested converter consumes
# the field object on failure.  It must release that reference on the successful path too.
bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-c -o "$WORK/nested_darrays.c" "$SOURCE" >/dev/null
grep -Fq 'Py_DECREF(field_obj); *destination = holder.value; return 0;' "$WORK/nested_darrays.c"
grep -Fq 'INTPTR_MIN' "$WORK/nested_darrays.c"
grep -Fq 'UINTPTR_MAX' "$WORK/nested_darrays.c"
"$PYTHON_BIN" - "$WORK/nested_darrays.c" <<'PY'
import pathlib, re, sys
generated = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
assert re.search(r'arg1_number > UINTPTR_MAX\).*?Py_XDECREF\(arg0_default\);', generated, re.S), (
    "optional pointer-width overflow path must release an earlier omitted scalar default"
)
assert "PyLong_AsUnsignedLongLong(arg0_obj)" in generated
assert re.search(r'PyLong_AsUnsignedLongLong\(arg0_obj\).*?PyErr_Occurred\(\)', generated, re.S)
assert re.search(r'u8 value out of range.*?Py_XDECREF\(arg0_default\);', generated, re.S), (
    "u8 range failure must release a previously materialized omitted container default"
)
PY

if ! command -v clang >/dev/null 2>&1 || ! "$PYTHON_BIN" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 8) else 1)' >/dev/null 2>&1; then
    echo "pymodule nested darrays manifest/stub smoke OK (native build unavailable)"
    exit 0
fi

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so -o "$WORK/nested_darrays$("$PYTHON_BIN" -c 'import sysconfig; print(sysconfig.get_config_var("EXT_SUFFIX"))')" "$SOURCE" >/dev/null
(cd "$WORK" && PYTHONPATH="$WORK" "$PYTHON_BIN" -) <<'PY'
import nested_darrays
import sys
import sysconfig

pointer_unsigned_max = 2 * sys.maxsize + 1
payload = [[1, 2, 3], [], [40, 50]]
assert nested_darrays.roundtrip(payload) == payload
assert nested_darrays.roundtrip_isize([[-sys.maxsize - 1, sys.maxsize], []]) == [[-sys.maxsize - 1, sys.maxsize], []]
assert nested_darrays.roundtrip_usize([[0, pointer_unsigned_max], []]) == [[0, pointer_unsigned_max], []]
assert nested_darrays.roundtrip_uintptr([[0, pointer_unsigned_max], []]) == [[0, pointer_unsigned_max], []]
assert nested_darrays.roundtrip_optional_isize([[None, -sys.maxsize - 1, sys.maxsize]]) == [[None, -sys.maxsize - 1, sys.maxsize]]
assert nested_darrays.roundtrip_optional_uintptr([[None, 0, pointer_unsigned_max]]) == [[None, 0, pointer_unsigned_max]]
assert nested_darrays.roundtrip_optional_isize_scalar(None) is None
assert nested_darrays.roundtrip_optional_isize_scalar(-sys.maxsize - 1) == -sys.maxsize - 1
assert nested_darrays.roundtrip_optional_uintptr_scalar(None) is None
assert nested_darrays.roundtrip_optional_uintptr_scalar(pointer_unsigned_max) == pointer_unsigned_max
assert nested_darrays.echo_u8(255) == 255
assert nested_darrays.echo_u8_after_default(value=255) == 255
assert nested_darrays.echo_u64(2**64 - 1) == 2**64 - 1
assert nested_darrays.echo_usize(pointer_unsigned_max) == pointer_unsigned_max
assert nested_darrays.echo_uintptr(pointer_unsigned_max) == pointer_unsigned_max
assert nested_darrays.optional_uintptr_defaults(value=0) == 0
try:
    nested_darrays.echo_uintptr_and_i64("bad", "bad")
except TypeError as exc:
    assert exc.parameter == "count"
else:
    raise AssertionError("later scalar parse error was attributed to the unsigned parameter")
try:
    nested_darrays.echo_uintptr("bad")
except TypeError as exc:
    assert exc.parameter == "value"
    assert exc.expected == "int"
else:
    raise AssertionError("non-integer unsigned scalar was accepted")
assert nested_darrays.count(payload) == 3
payload_refcount = sys.getrefcount(payload)
for _ in range(100):
    nested_darrays.roundtrip(payload)
assert sys.getrefcount(payload) == payload_refcount
deep_payload = [[[[1], []], [[2, 3]]], [], [[[4]]]]
assert nested_darrays.roundtrip_deep(deep_payload) == deep_payload
points = [[{"x": 1, "label": "a"}], [], [{"x": 2, "label": "b\x00c"}]]
assert nested_darrays.roundtrip_points(points) == points
deep_points = [[[{"x": 1, "label": "a"}], []], [], [[{"x": 2, "label": "b\x00c"}]]]
assert nested_darrays.roundtrip_points_deep(deep_points) == deep_points

class ClearingIndex:
    def __index__(self):
        first.clear()
        last.clear()
        rows.clear()
        return 3

if not sysconfig.get_config_var("Py_GIL_DISABLED"):
    assert nested_darrays.__elisa_stable_i64_rows__ == 1
    assert "__elisa_stable_i64_rows__" not in nested_darrays.__all__
    for convert in (nested_darrays.roundtrip, nested_darrays.roundtrip_optional_i64):
        first, last = [ClearingIndex(), 2], [4]
        rows = [first, last]
        assert convert(rows) == [[3, 2], [4]]
        assert not rows and not first and not last

        # A callback can first appear after a native prefix, mid-row.
        first, last = [0, -1, ClearingIndex(), 5], [7, 8]
        rows = [(2**62,), first, last]
        assert convert(rows) == [[2**62], [0, -1, 3, 5], [7, 8]]
        assert not rows and not first and not last

        class ClearingRow:
            def __iter__(self):
                rows.clear()
                last.clear()
                yield 9

        last = [10]
        rows = [[1], ClearingRow(), last]
        assert convert(rows) == [[1], [9], [10]]
        assert not rows and not last

    # Resume after compact values, including a missing entry, before callbacks.
    first, last = [None, -1, 7, ClearingIndex(), None], [8]
    rows = [(None, 1), first, last]
    assert nested_darrays.roundtrip_optional_i64(rows) == [[None, 1], [None, -1, 7, 3, None], [8]]
    assert not rows and not first and not last

optional = [[None, -1, 0], [], [1, None, 2**62, -2**63, None]]
assert nested_darrays.roundtrip_optional_i64(optional) == optional

class NegativeOne:
    def __index__(self):
        return -1

class InvalidIndex:
    calls = 0

    def __index__(self):
        self.calls += 1
        raise ValueError("invalid index")

for convert in (nested_darrays.roundtrip, nested_darrays.roundtrip_optional_i64):
    invalid = InvalidIndex()
    for bad, error in ((2**63, OverflowError), (-2**63 - 1, OverflowError),
                       ("bad", TypeError), (invalid, ValueError)):
        try:
            convert([[], [0] * 12 + [bad]])
        except error as exc:
            assert exc.path == "[1][12]", exc
        else:
            raise AssertionError("invalid nested integer accepted")
    assert invalid.calls == 1
    assert convert([[NegativeOne(), -2**63, 2**63 - 1]]) == [[-1, -2**63, 2**63 - 1]]
assert nested_darrays.roundtrip_optional_i64([[None, -1]]) == [[None, -1]]

for bad in ([[1, "bad"]], [None], [[2**63]]):
    try:
        nested_darrays.roundtrip(bad)
    except (OverflowError, TypeError, ValueError) as exc:
        if bad == [[1, "bad"]]:
            assert exc.path == "[0][1]"
            assert "at path [0][1]" in str(exc)
    else:
        raise AssertionError(f"invalid nested value accepted: {bad!r}")

for fn, bad in (
    (nested_darrays.echo_u8, 256),
    (lambda value: nested_darrays.echo_u8_after_default(value=value), 256),
    (nested_darrays.echo_u8, 2**64),
    (nested_darrays.echo_u64, -1),
    (nested_darrays.echo_u64, 2**64),
    (nested_darrays.echo_u64, 2**100),
    (nested_darrays.echo_usize, -1),
    (nested_darrays.echo_usize, pointer_unsigned_max + 1),
    (nested_darrays.echo_uintptr, -1),
    (nested_darrays.echo_uintptr, pointer_unsigned_max + 1),
    (lambda value: nested_darrays.optional_uintptr_defaults(value=value), pointer_unsigned_max + 1),
    (nested_darrays.roundtrip_isize, [[sys.maxsize + 1]]),
    (nested_darrays.roundtrip_optional_isize, [[sys.maxsize + 1]]),
    (nested_darrays.roundtrip_usize, [[pointer_unsigned_max + 1]]),
    (nested_darrays.roundtrip_optional_uintptr, [[pointer_unsigned_max + 1]]),
    (nested_darrays.roundtrip_optional_isize_scalar, sys.maxsize + 1),
    (nested_darrays.roundtrip_optional_uintptr_scalar, pointer_unsigned_max + 1),
):
    try:
        fn(bad)
    except OverflowError:
        pass
    else:
        raise AssertionError(f"out-of-range pointer-sized value accepted: {bad!r}")

print("pymodule nested darrays smoke OK")
PY
