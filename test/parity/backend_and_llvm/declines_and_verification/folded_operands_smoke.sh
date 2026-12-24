#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A sum, a product and `reduce_sum` have the type of what they add up. An operator beside one was
# declined as one between operands of unknown type, and taken for that of `i64` before.
#
# Usage: test/parity/backend_and_llvm/declines_and_verification/folded_operands_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/folded-operands.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "folded operands smoke FAIL: $*" >&2; exit 1; }

cat > "$work/run.elisa" <<'EOF'
include "std:collections.elisa"

def kept(value: u64) -> u64: value
def doubled(value: i64) -> i64: value * 2
def main() -> i32 can[Abort.Panic, Memory.Allocate]:
    small: darray[i64] = [1, 2, 3, 4, 5]
    large: darray[u64] = [18000000000000000000, 5]
    return 1 if (sum number in small where number > 2) * 10 + (count number in small where number > 2) != 123
    return 2 if (product number in small) / 7 != 17
    return 3 if not ((sum number in large) > 6)
    return 4 if (sum number in large) / 5 != 3600000000000000001
    return 5 if not (large[:].reduce_sum(kept) > 6)
    return 6 if small[:].reduce_sum(doubled) != 30 or reduce_sum(small[:], doubled) != 30
    return 7 if reduce_sum(large[:], kept) / 5 != 3600000000000000001
    return 8 if (sum number in small) - 20 >= 0
    0
EOF
for level in -O0 -O2; do
    "$ELISAC" "$level" -emit obj -o "$work/run.o" "$work/run.elisa" > "$work/log" 2>&1 || fail "$level: $(grep -v 'warning:' "$work/log" | head -3)"
    cc $ELISA_LINK_EXE_FLAGS "$work/run.o" "$RUNTIME" -o "$work/run"
    "$work/run" || fail "$level: exit $?; the number names the check in main"
done
echo "folded operands smoke OK"
