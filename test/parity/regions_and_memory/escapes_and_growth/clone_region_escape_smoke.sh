#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A clone allocates where it is made, so a clone made inside a `region` block lives in that
# region. Every spelling, including an explicit constructor, must reject
# storing a fresh copy into a longer-lived binding. Exercise independent
# copies, failed reads and explicit element types at both optimization levels.
#
# Usage: test/parity/regions_and_memory/escapes_and_growth/clone_region_escape_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURES="$REPO_ROOT/test/fixtures/clone_region_escape"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/clone-region-escape.XXXXXX")"
trap 'rm -rf "$work"' EXIT

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }
expected_line() {
  echo "$1.elisa:8:13-19: value in region \"scratch\" is stored into longer-lived region \"<inferred>\"; region \"scratch\" is freed first, leaving a dangling reference. Copy it into region \"<inferred>\" (or a region that outlives \"<inferred>\") before storing"
}

for fixture in reject_method reject_function reject_typed reject_constructor; do
  status=0
  "$ELISAC" -emit obj -o "$work/out.o" "$FIXTURES/$fixture.elisa" > "$work/out.txt" 2>&1 || status=$?
  actual="$(grep -v 'warning:' "$work/out.txt" | sed "s|^$FIXTURES/||" || true)"
  [ "$status" -eq 1 ] && [ "$actual" == "$(expected_line "$fixture")" ] || fail "$fixture: rc=$status
  expected: $(expected_line "$fixture")
  actual:   $actual"
done

for opt in -O0 -O2; do
  if "$ELISAC" "$opt" -emit obj -o "$work/wrong.o" "$FIXTURES/reject_element.elisa" > "$work/wrong.txt" 2>&1 ||
     [ -e "$work/wrong.o" ] || ! grep -Eq 'wrong_element|cannot clone' "$work/wrong.txt"; then
    fail "incompatible element constructor $opt: $(head -2 "$work/wrong.txt")"
  fi
done

for fixture in accept_inner accept_constructors; do
  for opt in -O0 -O2; do
    if ! "$ELISAC" "$opt" -emit obj -o "$work/accept.o" "$FIXTURES/$fixture.elisa" > "$work/out.txt" 2>&1; then
      fail "$fixture $opt rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    elif ! cc $ELISA_LINK_EXE_FLAGS "$work/accept.o" "$RUNTIME" -o "$work/accept" 2> "$work/link.txt"; then
      fail "$fixture $opt does not link"
    else
      "$work/accept" || fail "$fixture $opt exited $?"
    fi
  done
done

[ "$failures" -eq 0 ] || { echo "clone region escape smoke: $failures failure(s)" >&2; exit 1; }
echo "clone region escape smoke OK: 4 escaping copies refused, inner clone and owned constructors run"
