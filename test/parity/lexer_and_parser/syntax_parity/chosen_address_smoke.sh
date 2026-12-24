#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `&(first if condition else second)`: the chosen value lies nowhere, so it has no address. Both
# compilers passed it in the check and gave up in code generation. The address is chosen instead.
#
# Usage: test/parity/lexer_and_parser/syntax_parity/chosen_address_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/chosen-address.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "chosen address smoke FAIL: $*" >&2; exit 1; }

cat > "$work/refused.elisa" <<'EOF'
struct Pair:
    first: i64
def first_of(pair: Pair&) -> i64:
    pair.first
def made(first: i64) -> Pair:
    Pair{first: first}
def places(yes: bool, a: Pair&, b: Pair&) -> i64:
    first_of(&(a if yes else b))
def calls(yes: bool) -> i64:
    first_of(&(made(1) if yes else made(2)))
def main() -> i32:
    0
EOF
ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/refused.elisa" > "$work/out.txt" 2>&1 && fail "accepted"
for line in 8 10; do
  grep -Eq "refused\.elisa:$line:14-15: cannot take the address of a value that a condition chooses; bind it first" "$work/out.txt" || { cat "$work/out.txt" >&2; fail "line $line is not refused"; }
done

cat > "$work/taken.elisa" <<'EOF'
struct Pair:
    first: i64
def first_of(pair: Pair&) -> i64:
    pair.first
def chosen(yes: bool) -> i64:
    a = Pair{first: 1}
    b = Pair{first: 2}
    first_of(&a if yes else &b)
def main() -> i32:
    0 if chosen(true) == 1 and chosen(false) == 2 else 1
EOF
"$ELISAC" -emit obj -o "$work/taken.o" "$work/taken.elisa" > "$work/out.txt" 2>&1 || fail "rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
cc $ELISA_LINK_EXE_FLAGS "$work/taken.o" "$RUNTIME" -o "$work/taken"
"$work/taken" || fail "exited $?"
echo "chosen address smoke OK"
