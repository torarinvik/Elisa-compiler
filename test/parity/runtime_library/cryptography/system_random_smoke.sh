#!/usr/bin/env bash
# SystemRandom from elisacore_std/cryptography/system_random.elisa: draws random bytes from the
# host, handles a system call that is interrupted, gives few bytes or none (system_random.c),
# and asks each other system through the call that belongs to it.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
FIXTURES="$ROOT/test/fixtures/cryptography"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-system-random.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "system_random_smoke FAIL: $1" >&2; exit 1; }

case "$ELISA_HOST_OS" in
    Darwin) call=_CCRandomGenerateBytes stand_in=_stand_in ;;
    *) call=getrandom stand_in=stand_in ;;
esac
for level in 0 2; do
    "$STAGE1" -Wnever-leak=strict -emit obj "-O$level" -o "$WORK/random.o" "$FIXTURES/system_random.elisa" >"$WORK/compiler.out" 2>&1 \
        || fail "-O$level: $(cat "$WORK/compiler.out")"
    ! grep "elisacore_std/cryptography.*warning" "$WORK/compiler.out" || fail "the library warns"
    "$ELISA_LLVM_BIN_DIR/llvm-objcopy" --redefine-sym "$call=$stand_in" "$WORK/random.o" "$WORK/replaced.o"
    "$ELISA_LLVM_BIN_DIR/clang" -Wall -Wextra -Werror $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/random" "$FIXTURES/system_random.c" "$WORK/replaced.o" "$RUNTIME"
    "$WORK/random" || fail "at -O$level"
done

for target in aarch64-unknown-linux-gnu:getrandom x86_64-unknown-freebsd:getrandom x86_64-apple-macosx13.0:_CCRandomGenerateBytes \
              x86_64-w64-windows-gnu:BCryptGenRandom aarch64-w64-windows-gnu:BCryptGenRandom; do
    triple="${target%%:*}"
    "$STAGE1" -emit obj -O2 -target-triple "$triple" -o "$WORK/$triple.o" "$FIXTURES/system_random.elisa" >"$WORK/compiler.out" 2>&1 \
        || fail "$triple: $(cat "$WORK/compiler.out")"
    "$ELISA_LLVM_BIN_DIR/llvm-nm" --undefined-only "$WORK/$triple.o" | grep -Eq "(^|[[:space:]])(__imp_)?${target##*:}$" || fail "$triple does not call ${target##*:}"
done
echo 'system random smoke OK'
