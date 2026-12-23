#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `nothing: view[Pair] = []` is a view of no elements, whatever their type. The check passed it and
# the backend declined it. For a number, which is no list, `[]` is refused.
#
# Usage: test/parity/backend_and_llvm/values_and_layout/accepted_forms/empty_view_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/empty-view.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "empty view smoke FAIL: $*" >&2; exit 1; }

cat > "$work/program.elisa" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"

struct Pair:
    first: i64
    second: i64

struct Holder:
    pairs: view[Pair]

def held() -> Holder:
    nothing: view[Pair] = []
    Holder{pairs: nothing}

def summed(numbers: view[i64]) -> i64:
    for number in numbers |total: i64 = 0| -> total:
        total <- total + number

def main() -> i32:
    numbers: view[i64] = []
    return 1 if held().pairs.len != 0
    return 2 if numbers.len != 0 or summed(numbers) != 0
    0
EOF
for level in -O0 -O2; do
    "$ELISAC" -emit obj "$level" -o "$work/program.o" "$work/program.elisa" > "$work/out.txt" 2>&1 ||
        fail "$level refused: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    cc $ELISA_LINK_EXE_FLAGS "$work/program.o" "$RUNTIME" -o "$work/program"
    status=0; "$work/program" || status=$?
    [[ "$status" == 0 ]] || fail "$level: check $status failed"
done

sed 's/numbers: view.i64. = \[\]/numbers: i64 = []/' "$work/program.elisa" > "$work/refused.elisa"
cmp -s "$work/program.elisa" "$work/refused.elisa" && fail "the program to refuse is unchanged"
if "$ELISAC" -emit obj -o "$work/refused.o" "$work/refused.elisa" > "$work/out.txt" 2>&1; then fail "accepted an empty list for a number"; fi
[[ ! -e "$work/refused.o" ]] || fail "wrote an object for an empty list for a number"
echo "empty view smoke OK: at O0/O2"
