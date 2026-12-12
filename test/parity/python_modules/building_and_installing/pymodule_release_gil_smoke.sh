#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
PYTHON_BIN="${PYTHON_BIN:-${ELISA_PYTHON314_BIN:-python3}}"
export PYTHON_BIN

source_path="$ROOT/test/repro/python_modules/exports_and_names/pymodule_release_gil.elisa"
"$ROOT/scripts/elisac_stage1.sh" -Wnever-leak=strict -emit pymodule-c -o "$WORK/release_gil.c" "$source_path"
test "$(grep -c 'PyEval_SaveThread()' "$WORK/release_gil.c")" = 4
test "$(grep -c 'PyEval_RestoreThread(elisa_python_thread)' "$WORK/release_gil.c")" = 4
"$ROOT/scripts/elisac_stage1.sh" -Wnever-leak=strict -emit pymodule-so -o "$WORK/release_gil.so" "$source_path"
PYTHONPATH="$WORK" "$PYTHON_BIN" "$ROOT/scripts/run_with_timeout.py" 10 -- "$PYTHON_BIN" -P - <<'CHECK'
import os
from concurrent.futures import ThreadPoolExecutor

import release_gil

assert release_gil.value() == 17
assert release_gil.locked_value() == 23
assert release_gil.nothing() is None
assert release_gil.collection(4) == [0, 1, 2, 3]

# The ready byte comes from inside the native call. Python must resume
# while that call waits, then send a byte back to unblock it.
ready_read, ready_write = os.pipe()
value_read, value_write = os.pipe()
try:
    with ThreadPoolExecutor(max_workers=1) as worker:
        result = worker.submit(release_gil.exchange, ready_write, value_read)
        assert os.read(ready_read, 1) == b"\1"
        os.write(value_write, b"\x91")
        assert result.result(timeout=2) == 145
        result = worker.submit(release_gil.exchange, ready_write, -1)
        assert os.read(ready_read, 1) == b"\1"
        try:
            result.result(timeout=2)
        except release_gil.PipeError as error:
            assert error.payload == -1
        else:
            raise AssertionError("expected native error")
finally:
    for fd in (ready_read, ready_write, value_read, value_write):
        os.close(fd)

assert release_gil.value() == 17
CHECK
echo "Python binding GIL release smoke OK"
