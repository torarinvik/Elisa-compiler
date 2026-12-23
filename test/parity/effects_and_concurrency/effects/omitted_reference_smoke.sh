#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A struct literal that leaves out a field whose default refers to nothing: `above: view[u32]? = null`.
# The value was taken for a possible alias of a global, and each use of it was refused as "mutable
# global read requires can[Global]". A default that does refer to a global keeps that answer.
#
# Usage: test/parity/effects_and_concurrency/effects/omitted_reference_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/omitted-reference.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "omitted reference smoke FAIL: $*" >&2; exit 1; }

cat > "$work/taken.elisa" <<'EOF'
effect Asks:
    def asked(value: usize) -> usize
handler static Doubles for Asks:
    def asked(value: usize) -> usize:
        value * 2
struct Plan:
    count: usize
    above: view[u32]? = null
    name: sview = "plan"
def first(plan: Plan) -> usize can[Asks]:
    Asks.asked(plan.count)
def seen(plan: Plan&) -> usize:
    plan.count
def lent() -> usize:
    plan = Plan{count: 2}
    seen(&plan)
def field() -> usize:
    plan = Plan{count: 2}
    plan.count
def handled() -> usize:
    plan = Plan{count: 2}
    can Asks with Doubles():
        first(plan)
def main() -> i32:
    0 if lent() == 2 and field() == 2 and handled() == 4 else 1
EOF
"$ELISAC" -emit obj -o "$work/taken.o" "$work/taken.elisa" > "$work/out.txt" 2>&1 || fail "rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
cc $ELISA_LINK_EXE_FLAGS "$work/taken.o" "$RUNTIME" -o "$work/taken"
"$work/taken" || fail "exited $?"

cat > "$work/refused.elisa" <<'EOF'
global table: mutable i64 = 4
struct Reader:
    count: usize
    source: i64& = &table
def read() -> i64:
    reader = Reader{count: 2}
    reader.source
def main() -> i32:
    0
EOF
ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/refused.elisa" > "$work/out.txt" 2>&1 && fail "a default that refers to a global was taken for nothing"
grep -q "requires can\[Global\]" "$work/out.txt" || { cat "$work/out.txt" >&2; fail "refused for another reason"; }
echo "omitted reference smoke OK"
