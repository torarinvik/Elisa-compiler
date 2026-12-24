#!/usr/bin/env bash
# What a function builds outside the region of the class value that it returns is made in the
# memory of the call. The value takes that memory into its region, so it is there for as long as
# the object is, as it is for a caller in Elisa, and is freed with it.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule class call memory smoke SKIP (Python/Homebrew clang/runtime unavailable)"
    exit 0
fi

FIXTURE="$ROOT/test/repro/python_modules/owned_classes/pymodule_class_call_memory.elisa"
PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so -o "$WORK/kept_numbers.so" "$FIXTURE" >/dev/null

# Freed memory often keeps its bytes, so the allocator overwrites it.
PYTHONPATH="$WORK" MallocScribble=1 MallocPreScribble=1 MALLOC_PERTURB_=165 "$PYTHON_BIN" -P - <<'PY'
import gc
import resource
import sys

import kept_numbers as numbers

expected = sum(range(500))
made = [numbers.built(500), numbers.built_or_raised(500), numbers.refilled(numbers.empty(), 500), numbers.refilled(numbers.built(400), 500)]
named = numbers.named(500)
for _ in range(200):
    numbers.built(500)
gc.collect()
assert [numbers.total(value) for value in made] == [expected] * 4 and numbers.total_named(named) == expected

# What it grows later stays in its region too.
numbers.grow(made[0], 3)
assert numbers.total(made[0]) == expected + 3

for _ in range(100):
    try:
        numbers.built_or_raised(-1)
    except numbers.ElisaError:
        continue
    raise AssertionError("a negative count is accepted")


def peak():
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * (1 if sys.platform == "darwin" else 1024)


for _ in range(1000):
    numbers.refilled(numbers.built(500), 500)
before = peak()
for _ in range(20000):
    numbers.refilled(numbers.built(500), 500)
assert peak() - before < 16 * 1024 * 1024, "the memory of the calls is not freed with the objects"
PY
echo "pymodule class call memory smoke OK"
