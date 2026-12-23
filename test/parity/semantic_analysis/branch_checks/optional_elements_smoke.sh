#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Elements that may be absent, as in `view[usize?]`. `get values[at] else 0` checks the index, so its
# value is a `usize?` still, and two optionals are not compared with each other. The check took both
# and the backend declined them. Opening the element first is accepted.
#
# Usage: test/parity/semantic_analysis/branch_checks/optional_elements_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/optional-elements.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "optional elements smoke FAIL: $*" >&2; exit 1; }

# refused NAME MESSAGE BODY: the body, of a function over two views, is refused with the message.
refused() {
    printf 'def told(left: view[usize?], right: view[usize?], at: usize) -> bool can[Abort.Panic]:\n%s\n' "$3" > "$work/$1.elisa"
    if "$ELISAC" -emit obj -o "$work/$1.o" "$work/$1.elisa" > "$work/out.txt" 2>&1; then fail "accepted $1"; fi
    grep -qF "$2" "$work/out.txt" || fail "$1: another message: $(grep -v 'warning:' "$work/out.txt" | head -2 || true)"
}
refused elements 'cannot compare usize? and usize?: unwrap the optional first' '    left[at] == right[at]'
refused element_and_name 'cannot compare usize? and usize?: unwrap the optional first' '    kept: usize? = right[at]
    left[at] != kept'
refused checked_element 'comparison requires numeric operands' '    (get left[at] else 0) < at'
refused stored_element 'expects usize, got usize?' '    found: usize = get left[at] else 0
    found < at'
refused plain_element 'expects usize, got usize?' '    found: usize = left[at]
    found < at'
refused element_or_return 'expects usize, got usize?' '    found: usize = get left[at] else return false
    found < at'

cat > "$work/opened.elisa" <<'EOF'
def lower(scores: view[usize?], at: usize, score: usize) -> bool can[Abort.Panic]:
    if scores[at] is found:
        return found < score
    false

def is_absent(scores: view[usize?], at: usize) -> bool can[Abort.Panic]:
    scores[at] == null

def plain(scores: view[usize], at: usize) -> usize:
    get scores[at] else 9

def is_kept_absent(scores: view[usize?], at: usize) -> bool:
    found: usize? = get scores[at] else 9
    found == null

# References are compared by the address, absent ones too.
struct Node:
    value: i64
    next: Node&?

def share_next(left: Node&, right: Node&) -> bool:
    left.next == right.next

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    scores: darray[usize?] = [3, null]
    numbers: darray[usize] = [4, 5]
    return 1 if not lower(scores[:], 0, 4) or lower(scores[:], 1, 4) or lower(scores[:], 0, 3)
    return 2 if is_absent(scores[:], 0) or not is_absent(scores[:], 1)
    last: Node = Node{value: 1, next: null}
    first: Node = Node{value: 1, next: &last}
    second: Node = Node{value: 2, next: &last}
    return 4 if not share_next(&first, &second) or share_next(&first, &last)
    return 3 if plain(numbers[:], 1) != 5 or plain(numbers[:], 2) != 9
    return 5 if is_kept_absent(scores[:], 0) or not is_kept_absent(scores[:], 1) or is_kept_absent(scores[:], 2)
    0
EOF
for level in -O0 -O2; do
    "$ELISAC" -emit obj "$level" -o "$work/opened.o" "$work/opened.elisa" > "$work/out.txt" 2>&1 || fail "$level refused: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    cc $ELISA_LINK_EXE_FLAGS "$work/opened.o" "$REPO_ROOT/build/runtime/elisacore_runtime.o" -o "$work/opened"
    status=0; "$work/opened" || status=$?
    [[ "$status" == 0 ]] || fail "$level: check $status failed"
done
echo "optional elements smoke OK: 6 refused, opened elements run at O0/O2"
