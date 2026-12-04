#!/usr/bin/env bash
# A module's function must be usable as a C callback: `name.cast[void&]` inside the
# module yields that function's address, as it does for a top-level function.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/module-callback.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "module function callback smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

for level in -O0 -O2; do
    "$STAGE1" "$level" -emit exe -o "$WORK/sort$level" "$ROOT/test/repro/modules_and_visibility/module_namespacing/module_function_callback.elisa" >"$WORK/compile.log" 2>&1 || {
        cat "$WORK/compile.log" >&2
        fail "$level did not compile"
    }
    "$WORK/sort$level" || fail "$level: qsort did not order the values through the module's function"
done
echo "module function callback smoke OK"
