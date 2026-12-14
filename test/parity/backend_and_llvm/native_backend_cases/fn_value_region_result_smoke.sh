#!/usr/bin/env bash
# Function values whose result owns region storage take the caller's region as their last
# argument: a named function can be one, and a million calls through it and through a
# lambda stay within 64 MB, at -O0 and -O2.
#
# Usage: test/parity/backend_and_llvm/native_backend_cases/fn_value_region_result_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
SOURCE="$REPO_ROOT/test/fixtures/backend/fn_value_region_results.elisa"
work="$(mktemp -d "${TMPDIR:-/tmp}/fn-value-region.XXXXXX")"
trap 'rm -rf "$work"' EXIT

peak_bytes() {
  if [ "$(uname)" = Darwin ]; then
    /usr/bin/time -l "$1" 2>&1 >/dev/null | awk '/maximum resident set size/ {print $1}'
  else
    /usr/bin/time -v "$1" 2>&1 >/dev/null | awk -F': ' '/Maximum resident set size/ {print $2 * 1024}'
  fi
}

for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/program" "$SOURCE" > "$work/out.txt" 2>&1 || {
    echo "FAIL fn value region result $level: rejected" >&2; cat "$work/out.txt" >&2; exit 1; }
  status=0
  "$work/program" || status=$?
  [ "$status" -eq 0 ] || { echo "FAIL fn value region result $level: exited $status" >&2; exit 1; }
  peak="$(peak_bytes "$work/program")"
  [ -n "$peak" ] && [ "$peak" -lt 67108864 ] || { echo "FAIL fn value region result $level: peak $peak bytes" >&2; exit 1; }
done
echo "fn value region result smoke OK"
