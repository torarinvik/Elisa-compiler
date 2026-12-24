#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A protocol's functions without `self`: called on a type parameter, `Value.count(4)`, and on the
# type that implements them, `Item.count(4)`, with errors and results that own memory.
#
# Usage: test/parity/ownership_and_borrowing/protocols/protocol_functions_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURES="$REPO_ROOT/test/fixtures/protocol_functions"
work="$(mktemp -d "${TMPDIR:-/tmp}/protocol-functions.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

for source in "$FIXTURES"/*.elisa; do
  name="$(basename "$source" .elisa)"
  case "$name" in *.neg) continue ;; esac
  for level in -O0 -O2; do
    if ! "$ELISAC" $level -emit exe -o "$work/$name" "$source" > "$work/out.txt" 2>&1; then
      fail "$name $level: rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    else
      "$work/$name" || fail "$name $level: exited $?"
    fi
  done
done

expect_rejection() {
  if "$ELISAC" -emit check "$FIXTURES/$1.neg.elisa" > "$work/out.txt" 2>&1; then
    fail "$1: accepted"
  else
    grep -Fq -- "$2" "$work/out.txt" || fail "$1: other message: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
  fi
}
expect_rejection number_of_arguments 'Item.twice'
expect_rejection path_of_a_type '`::` follows a module, and a function of a type is called with a dot'
expect_rejection two_protocols 'label'
expect_rejection caught_error_missing 'Refusal.Other'

[ "$failures" -eq 0 ] || { echo "protocol functions smoke: $failures failure(s)" >&2; exit 1; }
echo "protocol functions smoke OK"
