#!/usr/bin/env bash
# A `fn(...) -> R` parameter of an exported function takes a Python callable: integers, floats,
# bools and `py::Object` cross both ways, an object a callable returns outlives the call, and a
# raise inside the callable (or a result of the wrong type) reaches the caller.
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

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import sys
import callables

assert callables.total(5, lambda index: index * index) == 30
assert callables.scaled(2.0, lambda value, flag: value * (10 if flag else 1)) == 22.0
assert callables.kept(6, lambda value: value % 2 == 0) == 3
first, second = object(), [1, 2]
assert callables.pick(first, second, lambda a, b: b) is second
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

held = ("held",)
before = sys.getrefcount(held)
for _ in range(1000):
    callables.pick(held, held, lambda a, b: a)
assert sys.getrefcount(held) == before
PY

grep -q 'def total(count: int, step: Callable\[\[int\], int\]) -> int' "$WORK/callables.pyi" \
    || { echo "pymodule callables smoke FAIL: the stub does not type the callable" >&2; exit 1; }
echo "pymodule callables smoke OK"
