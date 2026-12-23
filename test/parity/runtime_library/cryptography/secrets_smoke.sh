#!/usr/bin/env bash
# What std:cryptography promises about secrets, checked on programs and on machine code:
#   refused      programs that give a secret away are refused, and compile without that line
#   wiped        no piece of a secret is left where it lay, at -O0 and -O2
#   branch_free  the inner functions have no conditional branch, on arm64 and x86-64, at -O2
#   equal_time   under valgrind, no branch and no address depends on a secret, at -O0 and -O2;
#                needs valgrind and its headers, which exist on Linux
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
FIXTURES="$ROOT/test/fixtures/cryptography"
CLANG="$ELISA_LLVM_BIN_DIR/clang"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-secrets.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "secrets_smoke FAIL: $1" >&2; exit 1; }
compiled() { "$STAGE1" "$@" >"$WORK/compiler.out" 2>&1; }

# A name with .xfail in it is a program the compiler should refuse and does not yet.
for program in "$FIXTURES"/refused/*.elisa; do
    name="$(basename "$program" .elisa)"
    grep -q '# refused$' "$program" || fail "$name marks no line"
    sed '/# refused$/d' "$program" > "$WORK/twin.elisa"
    compiled -emit exe -O0 -o "$WORK/twin" "$WORK/twin.elisa" || fail "$name does not compile without its line: $(cat "$WORK/compiler.out")"
    "$WORK/twin" || fail "$name without its line exits with $?"
    if compiled -emit obj -O0 -o "$WORK/refused.o" "$program"; then
        [[ "$name" == *.xfail ]] || fail "$name was not refused"
        echo "XFAIL $name (known)"
    elif [[ "$name" == *.xfail ]]; then
        fail "$name is refused now: drop .xfail from its name"
    fi
done

for level in 0 2; do
    compiled -Wnever-leak=strict -emit obj "-O$level" -o "$WORK/wiped.o" "$FIXTURES/wiped.elisa" || fail "wiped -O$level: $(cat "$WORK/compiler.out")"
    ! grep "elisacore_std/cryptography.*warning" "$WORK/compiler.out" || fail "the library warns"
    prefix=""
    [[ "$ELISA_HOST_OS" == Darwin ]] && prefix=_
    "$ELISA_LLVM_BIN_DIR/llvm-objcopy" --redefine-sym "${prefix}free=${prefix}inspected_free" "$WORK/wiped.o" "$WORK/inspected.o"
    "$CLANG" -Wall -Wextra -Werror -O1 $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -pthread -o "$WORK/wiped" "$FIXTURES/wiped.c" "$WORK/inspected.o" "$RUNTIME"
    "$WORK/wiped" || fail "a secret is left in memory at -O$level"
done

conditional_arm64='[[:space:]](b\.[a-z]+|bc\.[a-z]+|cbn?z|tbn?z)[[:space:]]'
conditional_x86_64='[[:space:]](j[a-z]+|loop[a-z]*)[[:space:]]'
for architecture in arm64 x86_64; do
    triple=x86_64-unknown-linux-gnu
    [[ $architecture == arm64 ]] && triple=aarch64-unknown-linux-gnu
    compiled -emit obj -O2 -target-triple "$triple" -o "$WORK/branch_free.o" "$FIXTURES/branch_free.elisa" || fail "branch_free for $architecture: $(cat "$WORK/compiler.out")"
    pattern="conditional_$architecture"
    names="$(sed -n 's/^export fn \([a-z0-9_]*\).*/\1/p' "$FIXTURES/branch_free.elisa")"
    for name in $names; do
        "$ELISA_LLVM_BIN_DIR/llvm-objdump" -d --no-show-raw-insn --disassemble-symbols="$name" "$WORK/branch_free.o" > "$WORK/code"
        grep -Eq '[[:space:]]ret' "$WORK/code" || fail "$name has no code for $architecture"
        branches="$(grep -E "${!pattern}" "$WORK/code" | grep -vcE '[[:space:]]jmpq?[[:space:]]' || true)"
        case "$name" in
            control_*) [[ "$branches" -gt 0 ]] || fail "the check misses the branch of $name on $architecture" ;;
            *) [[ "$branches" -eq 0 ]] || fail "$name has $branches conditional branches on $architecture" ;;
        esac
    done
done

if command -v valgrind >/dev/null && [[ -e /usr/include/valgrind/memcheck.h ]]; then
    for level in 0 2; do
        compiled -emit obj "-O$level" -o "$WORK/equal_time.o" "$FIXTURES/equal_time.elisa" || fail "equal_time -O$level: $(cat "$WORK/compiler.out")"
        "$CLANG" -g -O1 -Wall -Wextra -Werror $ELISA_LINK_EXE_FLAGS -o "$WORK/equal_time" "$FIXTURES/equal_time.c" "$WORK/equal_time.o" "$RUNTIME"
        valgrind --quiet --error-limit=no --log-file="$WORK/valgrind.out" "$WORK/equal_time" > "$WORK/equal_time.out" \
            || fail "time depends on a secret at -O$level: $(cat "$WORK/equal_time.out" "$WORK/valgrind.out")"
        sed "s/^/  -O$level /" "$WORK/equal_time.out"
    done
else
    echo "secrets smoke SKIPPING equal_time: no valgrind here"
fi
echo 'secrets smoke OK'
