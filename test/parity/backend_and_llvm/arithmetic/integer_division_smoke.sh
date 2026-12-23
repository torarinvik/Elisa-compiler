#!/usr/bin/env bash
# Division of whole numbers.
#
# The fixtures of test/fixtures/backend/integer_division, at -O0 and at -O2:
#   - quotients.elisa checks its own answers for every type and sign;
#   - undefined_quotients.elisa stops with a trap for each division by zero in both
#     overflow modes, and for the smallest number divided by -1 where overflow traps. Where it
#     wraps, that quotient is the smallest number and the remainder 0 (exit 90);
#   - settled_divisors.elisa has no test of a divisor in its optimized code, since none can be
#     zero there, and none of a constant divisor at -O0 either.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/backend/integer_division"
[[ -x "$STAGE1" ]] || { echo "integer division smoke: no stage1 product at $STAGE1" >&2; exit 2; }
source "$ROOT/test/parity/shared/self_checking_programs.sh"
run_self_checking_programs "$FIXTURES/quotients.elisa"

work="$(mktemp -d "${TMPDIR:-/tmp}/elisa-integer-division.XXXXXX")"
trap 'rm -rf "$work" "$self_checking_work"' EXIT INT TERM HUP
unset ELISACORE_OVERFLOW
failed=0
# The trap is brk on AArch64 (SIGTRAP) and ud2 on x86-64 (SIGILL).
case "$(uname -m)" in x86_64) trap_status=132 ;; *) trap_status=133 ;; esac
fail() { echo "integer division smoke FAILED: $1" >&2; failed=$((failed + 1)); }

for level in -O0 -O2; do
    for mode in trap wrap; do
        program="$work/undefined$level$mode"
        if ! "$STAGE1" "$level" "-foverflow=$mode" -emit obj -o "$program.o" "$FIXTURES/undefined_quotients.elisa" > "$program.log" 2>&1 ||
            ! clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$program" "$FIXTURES/undefined_quotients.c" "$program.o" "$ROOT/build/runtime/elisacore_runtime.o" >> "$program.log" 2>&1; then
            fail "undefined_quotients.elisa did not build at $level with $mode: $(head -n 3 "$program.log")"
            continue
        fi
        for which in {1..17} {21..28}; do
            expected=$trap_status
            [[ "$which" -gt 20 && "$mode" == wrap ]] && expected=90
            { "$program" "$which"; } > /dev/null 2>&1
            status=$?
            [[ "$status" == "$expected" ]] || fail "case $which at $level with $mode gave $status, not $expected"
        done
    done
    if ! "$STAGE1" "$level" -emit llvm -o "$work/settled$level.ll" "$FIXTURES/settled_divisors.elisa" > "$work/settled.log" 2>&1; then
        fail "settled_divisors.elisa did not compile at $level: $(head -n 3 "$work/settled.log")"
    fi
done
for name in by_constant by_constant_unsigned by_guarded by_range; do
    grep -q "^define .*@$name(" "$work/settled-O2.ll" || fail "settled_divisors.elisa has no $name"
done
grep -q "llvm.trap" "$work/settled-O2.ll" && fail "a settled divisor is tested at -O2"
sed -n '/^define .*@tenth\(_and_rest\)\{0,1\}(/,/^}/p' "$work/settled-O0.ll" | grep -q "division\." && fail "a constant divisor is tested at -O0"

if [[ "$failed" -ne 0 ]]; then
    echo "integer division smoke: $failed failure(s)" >&2
    exit 1
fi
echo "integer division smoke: ok (zero stops in both modes, the smallest number by -1 stops or wraps)"
