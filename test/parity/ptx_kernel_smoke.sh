#!/usr/bin/env bash
# `-emit ptx` must write NVIDIA PTX in which an exported `@callconv(ptx_kernel)`
# function is a kernel entry point and a fixed-signature intrinsic keeps its name.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
SOURCE="$ROOT/test/repro/ptx_kernel.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ptx-kernel.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "ptx kernel smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

for level in -O0 -O2; do
    kernel="$WORK/kernel$level.ptx"
    "$STAGE1" "$level" -mcpu=sm_80 -emit ptx -o "$kernel" "$SOURCE" >"$WORK/compile.log" 2>&1 || {
        cat "$WORK/compile.log" >&2
        fail "$level did not compile"
    }
    grep -q '^\.target sm_80' "$kernel" || fail "$level did not target sm_80"
    grep -q '^\.visible \.entry relax(' "$kernel" || fail "$level did not emit a kernel entry"
    grep -q 'bar\.sync' "$kernel" || fail "$level did not lower the block barrier"
    ! grep -q 'call.*llvm\.nvvm' "$kernel" || fail "$level left an intrinsic as a call"
    echo "  $level: PTX kernel entry emitted"
done

# The marker is a no-op off the GPU, so kernel sources stay checkable on the host.
printf '@callconv(ptx_kernel)\ndef twice(value: i32) -> i32:\n    return value + value\n\nexport fn twice_exported(value: i32) -> i32 = twice\n' >"$WORK/host.elisa"
"$STAGE1" -emit llvm -o "$WORK/host.ll" "$WORK/host.elisa" >"$WORK/host.log" 2>&1 || { cat "$WORK/host.log" >&2; fail "host build rejected the marker"; }
! grep -q 'ptx_kernel' "$WORK/host.ll" || fail "host build applied the kernel convention"
echo "ptx kernel smoke OK"
