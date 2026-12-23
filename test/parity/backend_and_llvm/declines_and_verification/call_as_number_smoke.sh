#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `address.call_as[fn(i64) -> i64](21)` for an address held as a whole number, such as a `uintptr`.
# The check passed it and the backend declined the function without naming the cause. A value that is
# no address, as a truth value or a record, is refused by the check.
#
# Usage: test/parity/backend_and_llvm/declines_and_verification/call_as_number_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/call-as-number.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "call_as number smoke FAIL: $*" >&2; exit 1; }

cat > "$work/called.elisa" <<'EOF'
global seen: mutable i64 = 0
def twice(number: i64) -> i64:
    number * 2
def note(number: i64) -> void can[Global]:
    can Global.Write:
        seen <- number
def of_address(address: uintptr) -> i64:
    can Unsafe.PointerCast:
        address.call_as[fn(i64) -> i64](21)
def of_number(address: i64) -> i64:
    can Unsafe.PointerCast:
        address.call_as[fn(i64) -> i64](4)
def of_nothing(address: usize) -> void:
    can Unsafe.PointerCast:
        address.call_as[fn(i64) -> void](7)
def main() -> i32 can[Global]:
    can Unsafe.PointerCast:
        entry: fn(i64) -> i64 = twice
        noting: fn(i64) -> void can[Global] = note
        return 1 if of_address(entry.cast[uintptr]) != 42
        return 2 if of_number(entry.cast[i64]) != 8
        of_nothing(noting.cast[usize])
        can Global.Read:
            return 3 if seen != 7
        0
EOF
"$ELISAC" -emit obj -o "$work/called.o" "$work/called.elisa" > "$work/out.txt" 2>&1 || fail "rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
cc $ELISA_LINK_EXE_FLAGS "$work/called.o" "$RUNTIME" -o "$work/called"
"$work/called" || fail "exited $?"

cat > "$work/refused.elisa" <<'EOF'
struct Pair:
    first: i64
def truth(address: bool) -> i64:
    can Unsafe.PointerCast:
        address.call_as[fn(i64) -> i64](21)
def record(address: Pair) -> i64:
    can Unsafe.PointerCast:
        address.call_as[fn(i64) -> i64](21)
def text(address: sview) -> i64:
    can Unsafe.PointerCast:
        address.call_as[fn(i64) -> i64](21)
def reference(address: Pair&) -> i64:
    can Unsafe.PointerCast:
        address.call_as[fn(i64) -> i64](21)
def main() -> i32:
    0
EOF
cat > "$work/expected" <<'EOF'
5:16-17: invalid cast from bool to fn(i64) -> i64
8:16-17: invalid cast from Pair to fn(i64) -> i64
11:16-17: invalid cast from sview to fn(i64) -> i64
EOF
ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/refused.elisa" 2>&1 | grep -v 'warning:' | sed 's/^.*refused\.elisa://' > "$work/actual" || true
diff -u "$work/expected" "$work/actual" >&2 || fail "other calls refused"
echo "call_as number smoke OK"
