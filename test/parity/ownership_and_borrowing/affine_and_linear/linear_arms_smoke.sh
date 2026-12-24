#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A linear value in the arms of a `catch`, a `match` and a recovery. The check walked no arm of a
# `catch` value: one that every arm used up was refused as alive, and one used again afterwards, or
# forgotten in an arm that returns, was accepted. What an arm that returns used up was gone for the
# code after a `match`, and `try X else spent(move token)` kept the token where X succeeds.
#
# Stage1 must run used_up_run.elisa and refuse each function of refused.elisa whose name ends in
# `_refused`. It names the arm that forgets the value.
#
# Usage: test/parity/ownership_and_borrowing/affine_and_linear/linear_arms_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
FIXTURES="$REPO_ROOT/test/parity/fixtures/linear_arms"
work="$(mktemp -d "${TMPDIR:-/tmp}/linear-arms.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "linear arms smoke FAIL: $*" >&2; exit 1; }

"$ELISAC" -emit obj -o "$work/used_up.o" "$FIXTURES/used_up_run.elisa" > "$work/out.txt" 2>&1 ||
  fail "used_up_run.elisa refused: $(grep -v 'warning:' "$work/out.txt" | head -3 || true)"
cc $ELISA_LINK_EXE_FLAGS "$work/used_up.o" "$RUNTIME" -o "$work/used_up"
"$work/used_up" || fail "used_up_run.elisa exited $?; the number names the function that answered wrongly"

ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$FIXTURES/refused.elisa" > "$work/refused.txt" 2>&1 && fail "refused.elisa accepted"
# The functions that a line of the output points into, in source order.
grep -v 'warning:' "$work/refused.txt" | sed -nE 's/.*refused\.elisa:([0-9]+):.*linear value .*/\1/p' |
  awk 'NR == FNR { refused[$1] = 1; next }
       /^def / { name = $2; sub(/\(.*/, "", name) }
       FNR in refused && !(name in shown) { shown[name] = 1; print name }' - "$FIXTURES/refused.elisa" > "$work/found"
grep -o '^def [a-z_]*_refused' "$FIXTURES/refused.elisa" | cut -d' ' -f2 > "$work/expected"
diff "$work/expected" "$work/found" >&2 || fail "other functions refused"
line="$(grep -n '^def forgets_error_refused' "$FIXTURES/refused.elisa" | cut -d: -f1)"
grep -q "note: the arm at line $((line + 4)) does not consume it" "$work/refused.txt" || fail "the arm that forgets the value is not named"
line="$(grep -n '^def try_else_refused' "$FIXTURES/refused.elisa" | cut -d: -f1)"
grep -q "note: it is not consumed where the call at line $((line + 2)) succeeds" "$work/refused.txt" || fail "the path on which the call succeeds is not named"
echo "linear arms smoke OK: $(wc -l < "$work/expected" | tr -d ' ') functions refused"
