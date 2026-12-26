#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A view of a function's own storage must not stay where its caller finds it. stage1 refuses it in
# whatever form a whole value is stored through a reference, and where the function lends a list of
# its own to a call that keeps a view of it: itself, through another function, a generic one or a
# function value. A global and what an address refers to outlast the function as well. What lies in
# the caller's storage, is moved or is copied may be stored; that program runs. A store behind a
# reference that a local struct, tuple, optional value, variant or list holds lands where the
# reference leads.
#
# Usage: test/parity/regions_and_memory/escapes_and_growth/kept_storage_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURES="$REPO_ROOT/test/fixtures/kept_storage"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/kept-storage.XXXXXX")"
trap 'rm -rf "$work"' EXIT

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

for fixture in accept_kept_storage accept_bound_names accept_behind_references; do
  for level in -O0 -O2; do
    if ! "$ELISAC" "$level" -emit obj -o "$work/accepted.o" "$FIXTURES/$fixture.elisa" > "$work/out.txt" 2>&1; then
      fail "$fixture $level: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    elif ! cc $ELISA_LINK_EXE_FLAGS "$work/accepted.o" "$RUNTIME" -o "$work/accepted" 2> "$work/link.txt"; then
      fail "$fixture $level: does not link"
    else
      "$work/accepted" || fail "$fixture $level: exited $?"
    fi
  done
done

stored='value escapes its inferred region via store into longer-lived storage; the region is freed at scope exit. Give it an explicit lifetime — copy it into a caller-provided region param (def f[@r] ... -> ... @r) or a longer-lived region'
lent="call may store a value in region \"<inferred>\" into longer-lived storage through argument 1; region \"<inferred>\" is freed first, leaving a dangling reference. Copy it into the target's region (or a region that outlives it) before the call"
kept='call may retain a reference to function-local storage in a global; it dangles once the function returns. Store the value or owner by value, or clone it into a longer-lived region'

# refusals MESSAGE PLACE...: MESSAGE at each PLACE, LINE:COLUMN-COLUMN.
refusals() {
  local message="$1"
  shift
  printf "%s: $message\n" "$@"
}
# expect_refusals FIXTURE EXPECTED: these refusals and nothing else.
expect_refusals() {
  local fixture="$1" expected="$2" status=0 actual
  "$ELISAC" -emit obj -o "$work/out.o" "$FIXTURES/$fixture.elisa" > "$work/out.txt" 2>&1 || status=$?
  actual="$(grep -v 'warning:' "$work/out.txt" | sed "s|^$FIXTURES/$fixture.elisa:||" || true)"
  [ "$status" -eq 1 ] && [ "$actual" == "$expected" ] || fail "$fixture: rc=$status
$(diff <(printf '%s\n' "$expected") <(printf '%s\n' "$actual") || true)"
}
expect_refusals reject_whole_values "$(refusals "$stored" \
  34:13-17 35:13-18 36:13-17 37:20-21 38:23-24 39:14-19 40:13-17 44:26-27 45:13-14 49:44-46 50:13-18 55:9-13 57:17-21 61:20-24 \
  71:25-26 72:13-17 73:13-17 74:13-17 75:13-17 77:17-21 85:17-24 91:17-21)"
expect_refusals reject_lent_storage "$(refusals "$lent" \
  57:16-20 58:16-21 59:15-19 60:22-26 61:22-26 62:32-36 63:24-28 64:20-24 65:21-27 66:27-31 67:26-30 68:20-21 70:20-23 76:17-21 77:15-19)"
expect_refusals reject_in_globals "$(refusals "$stored" 23:29-30 24:18-22; refusals "$lent" 25:22-26; refusals "$kept" 26:17-18 27:23-27)"
expect_refusals reject_at_addresses "$(refusals "$stored" 12:16-20 14:25-26 15:37-38 23:25-26)"
expect_refusals reject_bound_names "$(refusals "$stored" 28:28-33 37:33-34)"
expect_refusals reject_behind_references "$(refusals "$lent" \
  141:27-31 142:35-39 143:26-30 144:29-33 145:35-39 146:28-32 147:26-30 148:35-39 149:27-31 150:27-31 151:39-43 \
  152:27-31 153:30-34 154:27-31 155:31-35 156:36-40 157:25-29 158:25-29 159:27-31 160:26-30 161:29-33; refusals "$stored" 167:31-32 174:26-27)"

[ "$failures" -eq 0 ] || { echo "kept storage smoke: $failures failure(s)" >&2; exit 1; }
echo "kept storage smoke OK: 71 stores and loans that leave a view of a function's own storage are refused; stored, moved and copied values of the caller run"
