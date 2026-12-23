#!/usr/bin/env bash
# Error enums of one name in several modules: Python gets a class of its own for each, with the
# module in its name, and a function raises the one that its own module means.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
STAGE1="$ROOT/scripts/elisac_stage1.sh"
export PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
export PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
export ELISA_CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"

if [[ ! -x "$PYTHON_BIN" || ! -x "$PYTHON_CONFIG" || ! -x "$ELISA_CLANG" || ! -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    echo "pymodule errors of one name smoke SKIP (Python 3.14/Homebrew clang/runtime unavailable)"
    exit 0
fi

bash "$STAGE1" -emit pymodule-so -o "$WORK/errors_of_one_name.so" "$ROOT/test/repro/python_modules/errors/pymodule_errors_of_one_name.elisa" >/dev/null
PYTHONPATH="$WORK" "$PYTHON_BIN" -P - <<'PY'
import errors_of_one_name as module

RAISED = {
    "read": [("Reader_Failure", "Closed", 1, None), ("Reader_Failure", "Empty", 2, None)],
    "write": [("Writer_Failure", "Full", 1, 77), ("Writer_Failure", "Denied", 2, None)],
    "write_line": [("Writer_Lines_Failure", "Unfinished", 2, None)],
    "copy": [("Reader_Failure", "Empty", 2, None), ("Writer_Lines_Failure", "TooLong", 1, None)],
    "copy_line": [("Lonely", "Lost", 1, None), ("Writer_Lines_Failure", "Unfinished", 2, None)],
}
CLASSES = {family for raised in RAISED.values() for family, _, _, _ in raised}

for name, raised in RAISED.items():
    function = getattr(module, name)
    for which, (family, variant, code, payload) in enumerate(raised):
        try:
            result = function(which)
        except module.ElisaError as error:
            found = (type(error).__name__, error.variant, error.code, error.payload)
            assert found == (family, variant, code, payload), (name, which, found)
            assert type(error) is getattr(module, family)
        else:
            raise AssertionError(f"{name}({which}) returned {result}")
    assert function(len(raised)) == len(raised)

assert CLASSES <= set(module.__all__)
assert "Failure" not in module.__all__
PY
for family in Reader_Failure Writer_Failure Writer_Lines_Failure Lonely; do
    grep -Fq "class $family(ElisaError):" "$WORK/errors_of_one_name.pyi"
done

echo "pymodule errors of one name smoke OK"
