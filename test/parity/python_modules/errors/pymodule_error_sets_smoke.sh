#!/usr/bin/env bash
# Exported functions whose `error[...]` names several enums, a part of one, or an alias: Python
# gets the exception of the enum that declares the error, with its variant and its code.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
FIXTURES="$ROOT/test/repro/python_modules/errors"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
export PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
export PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
export ELISA_CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$ELISA_CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule error sets smoke SKIP (Python 3.14/Homebrew clang/runtime unavailable)"
    exit 0
fi

bash "$STAGE1" -emit pymodule-so -o "$WORK/error_sets.so" "$FIXTURES/pymodule_error_sets.elisa" >/dev/null
PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import error_sets as module

THIRD = [("Third", "Corrupt", 1), ("Third", "Conflict", 3), ("Third", "Uncertain", 5)]
RAISED = {
    "raise_third": THIRD,
    "raise_third_first": [*THIRD, ("First", "Two", 2)],
    "raise_third_last": [*THIRD, ("First", "Two", 2)],
    "raise_third_directly": [*THIRD, ("First", "Two", 2)],
    "raise_either": [("First", "One", 1), ("First", "Two", 2), ("Second", "Alpha", 1), ("Second", "Beta", 2)],
    "raise_passed_on": [("First", "Two", 2), ("First", "Two", 2), ("Second", "Alpha", 1), ("Second", "Beta", 2)],
    "raise_renamed": [("Second", "Beta", 2)],
    "raise_either_renamed": [("Second", "Beta", 2), ("First", "Two", 2)],
    "raise_inner": [("Deep", "High", 2), ("First", "Two", 2)],
    "raise_one": [("First", "Two", 2)],
    "raise_some": [("First", "Two", 2), ("Second", "Beta", 2)],
    "raise_empty": [("Sized", "Empty", 1)],
    "raise_sized": [("Sized", "Empty", 1), ("Sized", "Full", 2)],
}
PAYLOADS = {("raise_sized", 1): 77}

for name, raised in RAISED.items():
    function = getattr(module, name)
    for which, (family, variant, code) in enumerate(raised):
        try:
            result = function(which)
        except module.ElisaError as error:
            found = (type(error).__name__, error.variant, error.code, error.function, error.payload)
            assert found == (family, variant, code, name, PAYLOADS.get((name, which))), (name, which, found)
            assert type(error) is getattr(module, family)
            assert type(error).variants[error.code - 1] == variant
            assert f"{family}.{variant}" in str(error), str(error)
        else:
            raise AssertionError(f"{name}({which}) returned {result}")
    assert function(len(raised)) == len(raised)

assert {"First", "Second", "Third", "Deep", "Sized"} <= set(module.__all__)
assert "Renamed" not in module.__all__
PY
grep -Fq '# raises Second, First' "$WORK/error_sets.pyi"
grep -Fq 'class Deep(ElisaError):' "$WORK/error_sets.pyi"
grep -A1 -F 'class Sized(ElisaError):' "$WORK/error_sets.pyi" | grep -Fq 'payload: int | None'

for mode in pymodule pymodule-c; do
    if bash "$STAGE1" -emit "$mode" -o "$WORK/refused" "$FIXTURES/pymodule_error_sets_with_values.elisa" > "$WORK/refused.log" 2>&1; then
        echo "a value in a set of several enums should be refused by -emit $mode" >&2
        exit 1
    fi
    grep -Fq 'cannot represent the errors of `raise_either`: `Sized.Full` carries a value' "$WORK/refused.log"
done

echo "pymodule error sets smoke OK"
