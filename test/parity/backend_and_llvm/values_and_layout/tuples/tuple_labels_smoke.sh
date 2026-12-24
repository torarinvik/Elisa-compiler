#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A tuple written with labels has fields of those names wherever its value goes: into a new name, out
# of a block, a loop or the branches of an `if`, and in a list. Its type was once positional there,
# and the backend declined `found.count`. A label that it does not have is refused.
#
# Usage: test/parity/backend_and_llvm/values_and_layout/tuples/tuple_labels_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/tuple-labels.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "tuple labels smoke FAIL: $*" >&2; exit 1; }

cat > "$work/program.elisa" <<'EOF'
def written(count: i64) -> i64:
    found = (count: count, bytes: 4)
    found.count * 10 + found.bytes

def out_of_a_block(count: i64) -> i64:
    found =
        text: sview = "four"
        used: i64 = text.len.i64()
        (count: count, bytes: used)
    found.count * 10 + found.bytes

def out_of_a_loop(count: i64) -> i64:
    found = for step in 0..<count |total: i64 = 0| -> (last: total, twice: total * 2):
        total <- total + step
    found.last * 100 + found.twice

def out_of_branches(number: i64) -> i64:
    found = (size: number, small: true) if number < 10 else (size: 10, small: false)
    found.size + 1 if found.small else found.size

def within(count: i64) -> i64:
    found = (outer: count, inner: (left: count + 1, right: count + 2))
    found.outer * 100 + found.inner.left * 10 + found.inner.right

def of_a_list(count: i64) -> i64 can[Abort.Panic, Memory.Allocate]:
    pairs = [(number: number, square: number * number) for number in 0..<count]
    pairs[3].number * 100 + pairs[3].square

def typed(count: i64) -> (count: i64, bytes: i64):
    found = (count: count, bytes: 4)
    found

def under_other_labels(count: i64) -> i64:
    first, second = typed(count)
    first * 10 + second

def by_position(count: i64) -> i64:
    found = (count, 4)
    found._0 * 10 + found[1]

def in_place(count: i64) -> i64:
    (count: count, bytes: 4).bytes

def main() -> i32:
    can Abort.Panic, Memory.Allocate:
        return 1 if written(5) != 54
        return 2 if out_of_a_block(5) != 54
        return 3 if out_of_a_loop(4) != 612
        return 4 if out_of_branches(3) != 4 or out_of_branches(30) != 10
        return 5 if within(1) != 123
        return 6 if of_a_list(4) != 309
        return 7 if typed(3).count != 3 or under_other_labels(3) != 34
        return 8 if by_position(3) != 34
        return 9 if in_place(3) != 4
        0
EOF
for level in -O0 -O2; do
    "$ELISAC" -emit obj "$level" -o "$work/program.o" "$work/program.elisa" > "$work/out.txt" 2>&1 ||
        fail "$level refused: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    cc $ELISA_LINK_EXE_FLAGS "$work/program.o" "$RUNTIME" -o "$work/program"
    status=0; "$work/program" || status=$?
    [[ "$status" == 0 ]] || fail "$level: check $status failed"
done

sed 's/found[.]bytes/found.size/' "$work/program.elisa" > "$work/refused.elisa"
cmp -s "$work/program.elisa" "$work/refused.elisa" && fail "the program to refuse is unchanged"
if "$ELISAC" -emit obj -o "$work/refused.o" "$work/refused.elisa" > "$work/out.txt" 2>&1; then fail "accepted a label that the tuple does not have"; fi
[[ ! -e "$work/refused.o" ]] || fail "wrote an object for a label that the tuple does not have"
echo "tuple labels smoke OK: a written tuple keeps its labels as a value at O0/O2"
