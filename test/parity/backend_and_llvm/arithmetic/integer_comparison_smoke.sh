#!/usr/bin/env bash
# Comparisons of whole numbers of different types.
#
# The fixtures of test/fixtures/backend/integer_comparison, at -O0 and at -O2:
#   - values.elisa and operands.elisa check their own answers;
#   - settled_signs.elisa tests no sign, since the types or values settle each one;
#   - view_lengths.elisa stops with a trap for a view from C that is longer than any
#     memory, on which the comparisons of a length rely.
# Stage0 has no part in this: it converts the right operand to the type of the left one.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/backend/integer_comparison"
[[ -x "$STAGE1" ]] || { echo "integer comparison smoke: no stage1 product at $STAGE1" >&2; exit 2; }
source "$ROOT/test/parity/shared/self_checking_programs.sh"
run_self_checking_programs "$FIXTURES/values.elisa" "$FIXTURES/operands.elisa"

work="$(mktemp -d "${TMPDIR:-/tmp}/elisa-integer-comparison.XXXXXX")"
trap 'rm -rf "$work" "$self_checking_work"' EXIT INT TERM HUP
failed=0
# The trap is brk on AArch64 (SIGTRAP) and ud2 on x86-64 (SIGILL).
case "$(uname -m)" in x86_64) trap_status=132 ;; *) trap_status=133 ;; esac
fail() { echo "integer comparison smoke FAILED: $1" >&2; failed=$((failed + 1)); }

for level in -O0 -O2; do
    program="$work/lengths$level"
    if ! "$STAGE1" "$level" -emit obj -o "$program.o" "$FIXTURES/view_lengths.elisa" > "$program.log" 2>&1 ||
        ! clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$program" "$FIXTURES/view_lengths.c" "$program.o" "$ROOT/build/runtime/elisacore_runtime.o" >> "$program.log" 2>&1; then
        fail "view_lengths.elisa did not build at $level: $(head -n 3 "$program.log")"
        continue
    fi
    { "$program"; } > /dev/null 2>&1
    status=$?
    [[ "$status" == 0 ]] || fail "a view of two elements at $level gave $status, not 0"
    { "$program" long; } > /dev/null 2>&1
    status=$?
    [[ "$status" == "$trap_status" ]] || fail "a view longer than any memory at $level gave $status, not $trap_status"
done

"$STAGE1" -O0 -emit llvm -o "$work/settled.ll" "$FIXTURES/settled_signs.elisa" > "$work/settled.log" 2>&1 ||
    fail "settled_signs.elisa did not compile: $(head -n 3 "$work/settled.log")"
for name in before_the_end is_above is_above_seven is_above_converted count_below; do
    sed -n "/^define .*@.*$name(/,/^}/p" "$work/settled.ll" > "$work/$name.ll"
    grep -q "icmp" "$work/$name.ll" || fail "settled_signs.elisa has no comparison in $name"
    grep -q "cmp.any_sign" "$work/$name.ll" && fail "$name tests a sign that is known"
done

if [[ "$failed" -ne 0 ]]; then
    echo "integer comparison smoke: $failed failure(s)" >&2
    exit 1
fi
echo "integer comparison smoke: ok (true of the values for every pair of types, in either order)"
