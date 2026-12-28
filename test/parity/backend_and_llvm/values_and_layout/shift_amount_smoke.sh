#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A shift by the width of the type or more. LLVM gives it no value, so an optimized program used to
# answer differently from an unoptimized one. A constant amount is refused by the check; an amount
# known only at run time traps for a signed value, and counts modulo the width for an unsigned one
# and under `-foverflow=wrap`.
#
# Usage: test/parity/backend_and_llvm/values_and_layout/shift_amount_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
source "$REPO_ROOT/test/parity/shared/assertions.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/shift-amount.XXXXXX")"
trap 'rm -rf "$work"' EXIT
failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

cat > "$work/shifts.elisa" <<'EOF'
extern atoi(text: cstr) -> i32
def word(value: u32, amount: u32) -> u32:
    value << amount
def long(value: u64, amount: u64) -> u64:
    value >> amount
def byte(value: u8, amount: u8) -> u8:
    value << amount
def signed(value: i64, amount: i64) -> i64:
    value << amount
def signed_right(value: i32, amount: i32) -> i32:
    value >> amount
def main() -> i32:
    one: i32 = atoi("1")
    return 1 if word(3, one.u32() + 32) != 6
    return 2 if long(12, one.u64() + 64) != 6
    return 3 if byte(3, one.u8() + 8) != 6
    return 4 if signed(3, one.i64()) != 6 or signed(1, one.i64() + 61) != 4611686018427387904
    return 5 if signed_right(-8, one + 1) != -2
    compound: mutable u16 = 3
    compound <<= one.u16() + 16
    return 6 if compound != 6
    7 if signed(3, one.i64() + 64) == 6 else 8
EOF
sed 's/signed(3, one.i64() + 64)/signed_right(12, one + 32)/' "$work/shifts.elisa" > "$work/shifts_right.elisa"
for program in shifts shifts_right; do
  for flags in "-O0" "-O2" "-O0 -foverflow=wrap" "-O2 -foverflow=wrap"; do
    expected="$ELISA_TRAP_STATUS"
    [[ "$flags" == *wrap ]] && expected=7
    # shellcheck disable=SC2086
    if ! "$ELISAC" $flags -emit obj -o "$work/$program.o" "$work/$program.elisa" > "$work/out.txt" 2>&1; then
      fail "$program $flags: rejected: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
    elif ! cc $ELISA_LINK_EXE_FLAGS "$work/$program.o" "$RUNTIME" -o "$work/$program" 2> "$work/link.txt"; then
      fail "$program $flags: does not link"
    else
      status=0
      { "$work/$program"; } > /dev/null 2>&1 || status=$?
      [ "$status" -eq "$expected" ] || fail "$program $flags: exited $status, expected $expected"
    fi
  done
done

cat > "$work/constants.elisa" <<'EOF'
const PLACES: u32 = 40
def taken(word: u32, long: u64, byte: u8) -> u64:
    (word << 31).u64() + (long >> 63) + (byte >> 7).u64() + (word.u64() << PLACES.u64())
def refused(word: u32, long: u64, byte: u8, whole: i64) -> void:
    print(word << 32)
    print(word >> PLACES)
    print(byte << 8)
    print(whole << 64)
    kept: mutable u16 = 1
    kept <<= 16
    print(kept)
def wide(value: u128, whole: i128) -> u128:
    print(value << 64)
    print(whole >> 127)
    print(value << 128)
    print(1 << 64)
    value >> 100
EOF
cat > "$work/expected" <<'EOF'
5 shift count is out of range for u32 (valid range 0..31)
6 shift count is out of range for u32 (valid range 0..31)
7 shift count is out of range for u8 (valid range 0..7)
8 shift count is out of range for i64 (valid range 0..63)
10 shift count is out of range for u16 (valid range 0..15)
15 shift count is out of range for every integer width (valid range 0..127)
16 shift count is out of range for every integer width (valid range 0..63)
EOF
ELISA_DIAGNOSTIC_STYLE=plain "$ELISAC" -emit check "$work/constants.elisa" 2>&1 | grep 'shift count' | sed -E 's|^[^:]*:([0-9]+)[^ ]* |\1 |' | sort -n > "$work/actual" || true
diff -u "$work/expected" "$work/actual" >&2 || fail "constants: other amounts refused"

[ "$failures" -eq 0 ] || { echo "shift amount smoke: $failures failure(s)" >&2; exit 1; }
echo "shift amount smoke OK"
