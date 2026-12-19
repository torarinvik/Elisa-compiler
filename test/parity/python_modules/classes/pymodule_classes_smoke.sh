#!/usr/bin/env bash
# Exported classes: objects that own one native value, borrowed and moved by the module's
# functions, refused when absent, aliased or re-entered, and freed when Python collects them.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule classes smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

FIXTURES="$ROOT/test/repro/python_modules/owned_classes"
bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/classes.json" "$FIXTURES/pymodule_classes.elisa" >/dev/null
python3 - "$WORK/classes.json" <<'PY'
import json
import sys

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
assert manifest["classes"] == [{"name": "Counter", "target": "Counter"}]
# The class's struct is not also a TypedDict record of the module.
assert all(record["name"] != "Counter" for record in manifest["structs"])
functions = {function["name"]: function for function in manifest["functions"]}
assert functions["start"]["return_class"] == "Counter"
assert functions["add"]["parameters"][0]["class"] == "Counter"
assert "class" not in functions["add"]["parameters"][1]
PY

for fixture in classes:pymodule_classes storage:pymodule_class_storage; do
    PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
        bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so \
        -o "$WORK/${fixture%%:*}.cpython-314-darwin.so" "$FIXTURES/${fixture#*:}.elisa" >/dev/null
done
grep -Fq "def add(counter: Counter, amount: int) -> None: ..." "$WORK/classes.pyi"
grep -Fq "def start(total: int) -> Counter: ..." "$WORK/classes.pyi"
grep -Fq "class Counter:" "$WORK/classes.pyi"

PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import gc
import resource

import classes
import storage


def refused(call, kind, text):
    try:
        call()
    except kind as error:
        assert text in str(error), str(error)
    else:
        raise AssertionError(f"expected {kind.__name__}: {text}")


counter = classes.start(5)
assert type(counter) is classes.Counter and "Counter" in classes.__all__
classes.add(counter, 7)
classes.add(counter, 3)
assert classes.total(counter) == 15
both = classes.merged(counter, counter)
assert classes.total(both) == 30
other = classes.start(2)
classes.absorb(counter, other)
assert classes.total(counter) == 17
assert classes.visit(counter, lambda total: total * 10) == 170

refused(lambda: classes.Counter(), TypeError, "cannot create 'classes.Counter' objects directly")
refused(lambda: classes.total(42), TypeError, "argument 'counter' must be classes.Counter, not int")
refused(lambda: classes.absorb(counter, counter), RuntimeError, "argument 'source': this classes.Counter is already borrowed")
assert classes.total(counter) == 17


def reenter(total):
    classes.add(counter, 1)
    return total


refused(lambda: classes.visit(counter, reenter), RuntimeError, "add() argument 'counter': this classes.Counter is already borrowed")
assert classes.total(counter) == 17

# Moving the value out leaves the object empty.
assert classes.finish(both) == 30 * 4  # total 30 after 2 + 2 steps
refused(lambda: classes.total(both), ValueError, "no longer holds its value")
refused(lambda: classes.finish(both), ValueError, "no longer holds its value")

assert classes.total(classes.checked_start(3)) == 3
refused(lambda: classes.checked_start(-1), classes.CounterError, "CounterError.Negative")

history = storage.history()
for value in range(10000):
    storage.record(history, float(value))
assert storage.length(history) == 10000
assert storage.sum(history) == float(sum(range(10000)))

# Each history owns a 4 KiB region: collecting 100000 of them must return it.
def peak_megabytes():
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 2**20

for _ in range(2000):
    storage.record(storage.history(), 1.0)
gc.collect()
before = peak_megabytes()
for _ in range(100000):
    grown = storage.history()
    for _ in range(20):
        storage.record(grown, 1.0)
del grown
gc.collect()
assert peak_megabytes() - before < 32, (before, peak_megabytes())
PY

echo "pymodule classes OK"
