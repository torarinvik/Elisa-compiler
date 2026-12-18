#!/usr/bin/env bash
# A `fn(...) -> R` parameter of an exported function takes a Python callable: integers, floats,
# bools and `py::Object` cross both ways, an object a callable returns outlives the call, and a
# raise inside the callable (or a result of the wrong type) reaches the caller. A view part is a
# typed memoryview of a copy, read-only for a `view`, copied back for a `mutable view` unless the
# callable raised, and safe to keep after the call.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule callables smoke SKIP (Python 3.14/Homebrew clang/runtime unavailable)"
    exit 0
fi

PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
    -o "$WORK/callables.cpython-314-darwin.so" \
    "$ROOT/test/repro/python_modules/object_semantics/pymodule_callables.elisa" >/dev/null

bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-c -o "$WORK/callables.c" \
    "$ROOT/test/repro/python_modules/object_semantics/pymodule_callables.elisa" >/dev/null
grep -q 'PyObject_Vectorcall(state->callable' "$WORK/callables.c"
grep -q 'PyObject_CallNoArgs(state->callable)' "$WORK/callables.c"

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import sys
import callables

class IdentityOnly:
    def __eq__(self, other):
        raise AssertionError("opaque identity must not call Python equality")

for left, right in (([], []), (IdentityOnly(), IdentityOnly())):
    assert callables.same_object(left, left)
    assert not callables.same_object(left, right)
    assert not callables.different_objects(left, left)
    assert callables.different_objects(left, right)

assert callables.total(5, lambda index: index * index) == 30
assert callables.scaled(2.0, lambda value, flag: value * (10 if flag else 1)) == 22.0
assert callables.kept(6, lambda value: value % 2 == 0) == 3
first, second = object(), [1, 2]
assert callables.select_object(first, second, False) is first
assert callables.select_object(first, second, True) is second
seen = []
assert callables.invoke(seen.append, (first,))
assert seen == [first]
seen.clear()
assert callables.pick(first, second, lambda a, b: b) is second
class Receiver:
    def pick(self, a, b):
        assert a is first and b is second
        return a

assert callables.pick(first, second, Receiver().pick) is first
assert callables.read_value(lambda: 42) == 42
assert callables.flag(False, lambda value: value is False)
assert callables.flag(True, lambda value: value is True)
made = callables.pick(first, second, lambda a, b: ("made", a))
assert made[0] == "made" and made[1] is first

def stop_at_two(index):
    if index == 2:
        raise ValueError("stop at two")
    return index

for callable_, expected in ((stop_at_two, ValueError), (lambda index: "text", TypeError)):
    try:
        callables.total(5, callable_)
    except expected:
        pass
    else:
        raise AssertionError(f"{expected.__name__} did not reach the caller")
try:
    callables.total(2, None)
except TypeError:
    pass
else:
    raise AssertionError("a non-callable was called")

def answer(input, output, chance):
    assert input.readonly and not output.readonly and chance.format == "d"
    output[0] = input[0] ^ 255
    output[1] = len(input)
    chance[0] = 0.75
    return 2
assert callables.answered(b"\x07\x02\x03", answer) == 2351
assert callables.answered(b"", lambda input, output, chance: len(input)) == 0
assert callables.summed(lambda small, single, wide: sum(small) + sum(single) + sum(wide)) == 1003.0
assert callables.summed(lambda small, single, wide: float(small.format + single.format + wide.format == "ifq")) == 1.0
kept = []
def keep(input, output, chance):
    kept.append(output[0:2])
    output[0] = 9
    return 0
assert callables.answered(b"\x01", keep) == 9
kept[0][0] = 5
assert list(kept[0]) == [5, 0]

def write_input(input, output, chance):
    input[0] = 1
    return 0

def raise_after_writing(input, output, chance):
    output[0] = 200
    raise KeyError("raised after writing")

def resize(input, output, chance):
    store = output.obj
    output.release()
    store.append(1)
    return 0

for callable_, expected in ((write_input, TypeError), (raise_after_writing, KeyError), (resize, ValueError)):
    try:
        callables.answered(b"\x01", callable_)
    except expected:
        pass
    else:
        raise AssertionError(f"{expected.__name__} did not reach the caller")

lent = b"\x01\x02"
before = sys.getrefcount(lent)
for _ in range(1000):
    callables.answered(lent, answer)
assert sys.getrefcount(lent) == before

held = ("held",)
before = sys.getrefcount(held)
for _ in range(1000):
    callables.pick(held, held, lambda a, b: a)
assert sys.getrefcount(held) == before
PY

grep -q 'def total(count: int, step: Callable\[\[int\], int\]) -> int' "$WORK/callables.pyi" \
    || { echo "pymodule callables smoke FAIL: the stub does not type the callable" >&2; exit 1; }
grep -q 'answer: Callable\[\[memoryview, memoryview, memoryview\], int\]) -> int' "$WORK/callables.pyi" \
    || { echo "pymodule callables smoke FAIL: the stub does not type a callable's views" >&2; exit 1; }
cat > "$WORK/required_object.elisa" <<'ELISA'
extern consume(value: py::Object) -> i64
def invalid() -> i64:
    consume(null)
ELISA
if bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$WORK/required_object.o" "$WORK/required_object.elisa" >"$WORK/diagnostic" 2>&1; then
    echo "required Python object accepted null" >&2
    exit 1
fi
grep -Eq 'invalid@|non-null|optional' "$WORK/diagnostic"
echo "pymodule callables smoke OK"
