#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `==` and `!=` on tuples compare the elements at each position, texts by their bytes and tuples
# within them the same way, and evaluate each side once. The check passed it and the backend declined
# it. Tuples of different lengths are refused.
#
# Usage: test/parity/backend_and_llvm/values_and_layout/tuples/tuple_equality_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/tuple-equality.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "tuple equality smoke FAIL: $*" >&2; exit 1; }

cat > "$work/program.elisa" <<'EOF'
include "std:elisacore_runtime_prelude.elisa"

error Refused:
    Always

global calls: mutable i64 = 0

def tried(value: i64) -> (first: i64, second: i64) error[Refused]:
    raise Refused.Always if value < 0
    (value, value + 1)

def alike(value: i64, other: i64) -> bool error[Refused]:
    (try tried(value)) == (try tried(other))

def counted(value: i64) -> (number: i32, name: sview, inside: (left: f64, right: bool)) can[Global]:
    can Global{Read,Write}:
        calls <- calls + 1
    (value.i32(), "name", (value.f64(), true))

def main() -> i32 can[Global]:
    can Global{Read,Write}:
        return 1 if not (get alike(3, 3) else false) or (get alike(3, 4) else true)
        return 2 if get alike(-1, 3) else false
        return 3 if counted(2) != counted(2) or counted(2) == counted(3)
        return 4 if calls != 4
        held = counted(5)
        other = counted(5)
        return 5 if held != other or not (held == other)
        return 6 if held == (5, "nam", (5.0, true)) or held != (5, "name", (5.0, true)) or not ((5, "name", (5.0, true)) == held)
        unlike: bool = held != counted(6)
        0 if unlike else 7
EOF
for level in -O0 -O2; do
    "$ELISAC" -emit obj "$level" -o "$work/program.o" "$work/program.elisa" > "$work/out.txt" 2>&1 ||
        fail "$level refused: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    cc $ELISA_LINK_EXE_FLAGS "$work/program.o" "$RUNTIME" -o "$work/program"
    status=0; "$work/program" || status=$?
    [[ "$status" == 0 ]] || fail "$level: check $status failed"
done

sed 's/held == other/held == (5, 5)/' "$work/program.elisa" > "$work/refused.elisa"
cmp -s "$work/program.elisa" "$work/refused.elisa" && fail "the program to refuse is unchanged"
if "$ELISAC" -emit obj -o "$work/refused.o" "$work/refused.elisa" > "$work/out.txt" 2>&1; then fail "accepted tuples of different lengths"; fi
[[ ! -e "$work/refused.o" ]] || fail "wrote an object for tuples of different lengths"
echo "tuple equality smoke OK: elements compared at O0/O2"
