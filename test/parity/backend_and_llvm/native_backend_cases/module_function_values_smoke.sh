#!/usr/bin/env bash
# Generic calls infer their type arguments from function values named in the caller's
# module, bare or by path; a permission-generic row accepts an allocating function; and a
# reference field passed where its target is expected passes the value. At -O0 and -O2.
#
# Usage: test/parity/backend_and_llvm/native_backend_cases/module_function_values_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
SOURCE="$REPO_ROOT/test/fixtures/backend/module_function_values.elisa"
work="$(mktemp -d "${TMPDIR:-/tmp}/module-function-values.XXXXXX")"
trap 'rm -rf "$work"' EXIT

for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/program" "$SOURCE" > "$work/out.txt" 2>&1 || {
    echo "FAIL module function values $level: rejected" >&2; cat "$work/out.txt" >&2; exit 1; }
  status=0
  "$work/program" || status=$?
  [ "$status" -eq 0 ] || { echo "FAIL module function values $level: exited $status" >&2; exit 1; }
done
echo "module function values smoke OK"
