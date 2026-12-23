#!/usr/bin/env bash
# A C user links an object with `cc program.o`, and on Linux that makes a program which the
# system may load at any address. So an object for Linux or a BSD holds no absolute address in
# its code, and still reaches its own functions and variables by their distance, without the
# table of addresses that a shared library needs. ELISA_STAGE1_PIC=1 asks for the latter.
# Usage: test/parity/backend_and_llvm/declines_and_verification/program_object_link_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
unset ELISA_STAGE1_PIC
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-program-object.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "program_object_link_smoke FAIL: $1" >&2; exit 1; }

# What refers to an address: a variable, a table of numbers, a table of texts, a function used
# as a value, a lambda and an exported function that the program calls itself.
cat > "$WORK/program.elisa" <<'EOF'
global mutable counter: i64 = 0
const WEIGHTS: i64[4] = [3, 5, 7, 11]

extern puts(text: cstr) -> i32

def weigh(value: i64) -> i64:
    WEIGHTS[(value % 4).usize()]

def count_up(value: i64) -> i64 can[Global{Read,Write}]:
    can Global{Read,Write}:
        counter <- counter + value
        return counter

def name_of(value: i64) -> cstr:
    when value:
        0 -> "none"
        1 -> "one"
        2 -> "two"
        3 -> "three"
        4 -> "four"
        5 -> "five"
        _ -> "many"

def apply(action: fn(i64) -> i64, value: i64) -> i64:
    action(value)

export fn image_weight(value: i64) -> i64 = weigh
export fn image_count(value: i64) -> i64 can[Global{Read,Write}] = count_up

def main(arguments: i32) -> i32 can[Global{Read,Write}]:
    one = arguments.i64()
    _ = puts(name_of(one + 1))
    can Global{Read,Write}:
        total = count_up(one) + count_up(2) + apply(weigh, one + 1) + apply(fn(value: i64) => value * one, 4)
        return total.i32()
EOF

# relocations TRIPLE LEVEL: the kinds of reference in the object's code, and what they name.
relocations() {
  "$STAGE1" -emit obj -target-triple "$1" "-$2" -o "$WORK/object.o" "$WORK/program.elisa" >"$WORK/log" 2>&1 \
    || fail "no object for $1 at $2: $(grep -v 'warning:' "$WORK/log" | head -1)"
  "$ELISA_LLVM_BIN_DIR/llvm-readobj" -r "$WORK/object.o" | grep -E '^ +0x' || true
}
for level in O0 O2; do
  for triple in x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu x86_64-unknown-freebsd; do
    found="$(relocations "$triple" "$level")"
    ! grep -E ' R_(X86_64_(32S?|16|8)|AARCH64_ABS(32|16)) ' <<<"$found" || fail "an absolute address in the code for $triple at $level"
    ! grep -E 'GOT.* (counter|image_[a-z]+|def\.[a-z_]+|weigh|count_up)( |$)' <<<"$found" || fail "a definition is reached through the table of addresses for $triple at $level"
  done
done
found="$(ELISA_STAGE1_PIC=1 relocations x86_64-unknown-linux-gnu O2)"
! grep -E ' R_X86_64_32S? ' <<<"$found" || fail "an absolute address in the code of a shared library"

# On this machine, with the C compiler as it comes and no flag at all.
for level in O0 O2; do
  "$STAGE1" -emit obj "-$level" -o "$WORK/program.o" "$WORK/program.elisa" >"$WORK/log" 2>&1 || fail "no object at $level: $(cat "$WORK/log")"
  cc "$WORK/program.o" -o "$WORK/program" >"$WORK/log" 2>&1 || fail "cc does not link the object at $level: $(cat "$WORK/log")"
  status=0
  elisa_run_timeout 10 "$WORK/program" >"$WORK/out" || status=$?
  [[ "$status" -eq 15 && "$(cat "$WORK/out")" == two ]] || fail "the program at $level printed '$(cat "$WORK/out")' and ended with $status"
done
if [[ "$ELISA_HOST_OS" == Linux ]]; then
  "$ELISA_LLVM_BIN_DIR/llvm-readobj" --file-headers "$WORK/program" | grep -q 'Type: SharedObject' || echo 'note: this C compiler links programs at a fixed address'
fi
echo 'program object link smoke OK: cc links an object of the compiler without a flag'
