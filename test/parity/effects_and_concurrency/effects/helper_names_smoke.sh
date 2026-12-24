#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Effectful helpers that share their name with other functions. The lowering for a handler finds the
# function a call runs by its module, imports and number of arguments, never by the name alone.
#
# Usage: test/parity/effects_and_concurrency/effects/helper_names_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURES="$REPO_ROOT/test/fixtures/effects/helper_names"
work="$(mktemp -d "${TMPDIR:-/tmp}/helper-names.XXXXXX")"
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
expect_rejection overload_by_type '17: effectful helper "chosen" requires an installed handler for abstract effect "Ask"; another "chosen" of its module takes as many arguments'
expect_rejection namesake_has_the_handler '19: effectful helper "followed" requires an installed handler for abstract effect "Ask"'
expect_rejection imported_without_handler '24: effectful helper "followed" requires an installed handler for abstract effect "Ask"'

[ "$failures" -eq 0 ] || { echo "helper names smoke: $failures failure(s)" >&2; exit 1; }
echo "helper names smoke OK"
