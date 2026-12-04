#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

check_case() {
  local source="$1"
  local expected="$2"
  local output
  output="$(printf '%s' "$source" | "$REPO_ROOT/build/parse_report")"
  [[ "$output" == *"$expected"* ]] || {
    echo "missing array-bounds diagnostic: $expected" >&2
    printf '%s\n' "$output" >&2
    exit 1
  }
}

check_case $'const IDX: usize = 4\n\ndef bad() -> u8:\n    buf: u8[4] = zeroed\n    return buf[IDX]\n' "constant index 4 out of bounds for u8[4]"
check_case $'def bad() -> view[u8]:\n    buf: u8[4] = zeroed\n    return buf[2:5]\n' 'constant slice end 5 out of bounds for array of length 4'
check_case $'def bad() -> view[u8]:\n    buf: u8[4] = zeroed\n    return buf[3:1]\n' 'constant slice start 3 is after end 1'
check_case $'def bad(n: usize) -> void:\n    buf: u8[n] = zeroed\n' 'array size must be a compile-time integer'
check_case $'def bad(buf: u8[4]) -> u8[5]:\n    return buf\n' 'return type expects u8[5], got u8[4]'

echo "array bounds smoke OK"
