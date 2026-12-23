#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `match chosen:` where `chosen` is a reference to an enum: each arm tests and binds the enum it
# refers to, in a statement, a value and a return. The check passed it and the backend declined it. A
# variant of another enum is refused.
#
# Usage: test/parity/backend_and_llvm/values_and_layout/accepted_forms/match_behind_reference_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/match-behind-reference.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "match behind a reference smoke FAIL: $*" >&2; exit 1; }

cat > "$work/program.elisa" <<'EOF'
enum Chosen:
    All(count: i64)
    Some(cases: darray[i64])
    Pair(left: i64, right: sview)
    None

def count_of(chosen: Chosen&) -> i64:
    match chosen:
        Chosen.All(count): count
        Chosen.Some(cases): cases.count.i64()
        Chosen.Pair(left, right): left + right.len.i64()
        Chosen.None: 0

def valued(chosen: Chosen&) -> i64:
    counted: i64 = match chosen:
        Chosen.All(count): count * 2
        Chosen.Pair(left, _): left
        _: -1
    counted

def handed(chosen: Chosen&) -> i64:
    first = match chosen:
        Chosen.All(count) if count > 5: 1
        Chosen.All(_) | Chosen.None: 2
        _: 3
    first + match chosen:
        Chosen.Some(cases):
            doubled: i64 = cases.count.i64() * 2
            doubled * 10
        _: 0

def returned(chosen: Chosen&) -> i64:
    return match chosen:
        Chosen.All(count): count
        _: 0

def main() -> i32:
    can Memory.Allocate, Abort.Panic:
        all: Chosen = Chosen.All(3)
        some: Chosen = Chosen.Some([1, 2])
        pair: Chosen = Chosen.Pair(4, "four")
        none: Chosen = Chosen.None
        return 1 if count_of(&all) != 3 or count_of(&some) != 2 or count_of(&pair) != 8 or count_of(&none) != 0
        return 2 if valued(&all) != 6 or valued(&some) != -1 or valued(&pair) != 4
        return 3 if handed(&all) != 2 or handed(&some) != 43 or handed(&none) != 2 or handed(&pair) != 3
        return 4 if returned(&all) != 3 or returned(&pair) != 0
        0
EOF
for level in -O0 -O2; do
    "$ELISAC" -emit obj "$level" -o "$work/program.o" "$work/program.elisa" > "$work/out.txt" 2>&1 ||
        fail "$level refused: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    cc $ELISA_LINK_EXE_FLAGS "$work/program.o" "$RUNTIME" -o "$work/program"
    status=0; "$work/program" || status=$?
    [[ "$status" == 0 ]] || fail "$level: check $status failed"
done

sed 's/Chosen.None: 0/Other.None: 0/' "$work/program.elisa" > "$work/refused.elisa"
cmp -s "$work/program.elisa" "$work/refused.elisa" && fail "the program to refuse is unchanged"
if "$ELISAC" -emit obj -o "$work/refused.o" "$work/refused.elisa" > "$work/out.txt" 2>&1; then fail "accepted a variant of another enum"; fi
[[ ! -e "$work/refused.o" ]] || fail "wrote an object for a variant of another enum"
echo "match behind a reference smoke OK: statements and values at O0/O2"
