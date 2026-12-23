#!/usr/bin/env bash
# An exported class may have any field whose type keeps no storage: an optional number, an enum with
# plain payloads, and structs, tuples and fixed arrays of those. A field whose type can hold a list,
# a text or a view is refused, however deep inside the type it lies.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "pymodule class plain fields smoke FAILED: $1" >&2; exit 1; }

# refuses TYPE: a class with a field of TYPE is refused for that field.
refuses() {
    cat >"$WORK/refused.elisa" <<PROGRAM
include "std:collections.elisa"

enum Listed:
    Nothing
    Rows(rows: darray[i64])

enum Named:
    Nothing
    Name(name: sview)

enum Deep:
    Nothing
    Inside(row: Row)

struct Row:
    number: i64
    values: darray[i64]

struct Seen:
    values: view[f64]

struct Exported:
    number: i64
    field: mutable $1

def number(value: Exported&) -> i64:
    value.number

export pymodule refused:
    class Exported = Exported
    fn number
PROGRAM
    if bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule -o "$WORK/out" "$WORK/refused.elisa" >"$WORK/log" 2>&1; then
        fail "a field of type $1 was accepted"
    fi
    grep -Fq 'class `Exported`: field `field` keeps storage the value does not own' "$WORK/log" || fail "$1: $(grep -v 'warning:' "$WORK/log" | head -3)"
}
for refused in 'darray[i64]' 'sview' 'view[f64]' 'dict[i64, i64]' 'darray[i64]?' 'sview?' 'view[f64]?' Listed Named Deep 'Listed?' Row Seen 'Row?' 'Row[4]' 'sview[2]' '(count: i64, text: sview)' '(count: i64, rows: darray[i64])'; do
    refuses "$refused"
done

PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule class plain fields smoke SKIP (Python/Homebrew clang/runtime unavailable); the refusals are OK"
    exit 0
fi

FIXTURE="$ROOT/test/repro/python_modules/owned_classes/pymodule_class_plain_fields.elisa"
for level in -O0 -O2; do
    mkdir "$WORK/$level"
    PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
        bash "$ROOT/scripts/elisac_stage1.sh" "$level" -emit pymodule-so -o "$WORK/$level/plain_fields.so" "$FIXTURE" >/dev/null
    MallocScribble=1 MallocPreScribble=1 MALLOC_PERTURB_=165 PYTHONPATH="$WORK/$level" "$PYTHON_BIN" -P - <<'PY'
import plain_fields as module


def total(number: int) -> float:
    return number + (number + 0.5) + (number * 100 + 25)


values = [module.plain() for _ in range(50)]
for value in values:
    assert module.number(value) is None and module.fraction(value) is None and module.limit(value) is None
    assert module.asked(value) == -1 and module.maybe_asked(value) == -1 and not module.is_green(value)
    assert module.held(value) == -1 and module.maybe_held(value) == -1 and module.several(value, 1) == -1
for number, value in enumerate(values):
    module.fill(value, number)
for number, value in enumerate(values):
    assert module.number(value) == number and module.fraction(value) == number + 0.5 and module.limit(value) == number + 1
    assert module.asked(value) == number * 100 + 50 and module.maybe_asked(value) == number and module.is_green(value)
    assert module.held(value) == total(number) and module.maybe_held(value) == total(number + 1)
    assert [module.several(value, place) for place in range(3)] == [-1, total(number + 2), -1]
    assert module.pair_total(value) == number + 1.5
    module.empty(value)
    assert module.number(value) is None and module.asked(value) == -1 and module.maybe_held(value) == -1
    assert module.fraction(value) == number + 0.5

mixed = module.mixed()
for number in range(1000):
    assert module.ask(mixed, number) == number + 1
assert module.mixed_asked(mixed) == 99900 and module.changed_total(mixed) == 499500
PY
done
echo "pymodule class plain fields smoke OK"
