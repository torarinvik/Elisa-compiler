#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../../../../scripts/platform.sh"
root=$(cd "$(dirname "$0")/../../../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
bash "$root/scripts/elisac_stage1.sh" -emit pymodule-so -o "$work/writable_record.so" \
    "$root/test/repro/python_modules/structs_and_buffers/pymodule_writable_record.elisa"
PYTHONPATH="$work" "$PYTHON_BIN" "$root/test/parity/python_modules/building_and_installing/pymodule_writable_record_smoke.py"
