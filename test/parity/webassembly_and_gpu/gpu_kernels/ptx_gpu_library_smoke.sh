#!/usr/bin/env bash
# The standard library's GPU module must compile to PTX the CUDA driver accepts:
# thread positions and math become instructions, a `BlockShared` global becomes
# block-shared memory, both barriers are present, and only the kernel entry point
# is visible outside the module, because PTX accepts no dotted names.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
SOURCE="$ROOT/test/repro/code_generation/gpu_and_host_targets/ptx_gpu_library.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ptx-gpu-library.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "ptx gpu library smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

for level in -O0 -O2; do
    kernel="$WORK/kernel$level.ptx"
    "$STAGE1" "$level" -mcpu=sm_80 -emit ptx -o "$kernel" "$SOURCE" >"$WORK/compile.log" 2>&1 || {
        cat "$WORK/compile.log" >&2
        fail "$level did not compile"
    }
    grep -q '^\.visible \.entry squash(' "$kernel" || fail "$level did not emit the kernel entry"
    grep -Eq '^[[:space:]]*\.shared .*partial_sums' "$kernel" || fail "$level did not place the BlockShared global in block-shared memory"
    grep -q 'ex2\.approx\.f32' "$kernel" || fail "$level did not lower the exponential"
    grep -q 'lg2\.approx\.f32' "$kernel" || fail "$level did not lower the logarithm"
    grep -q 'sqrt\.rn\.f32' "$kernel" || fail "$level did not lower the square root"
    grep -q 'barrier\.sync' "$kernel" || fail "$level did not lower the block barrier"
    grep -Eq 'atom\.acq_rel\.gpu\.(global\.)?add' "$kernel" || fail "$level did not emit the grid barrier's atomic add"
    ! grep -Eq '^\.visible \.(func|global)' "$kernel" || fail "$level left a helper visible outside the module"
    ! grep -Eq '^\.(visible \.)?func .*[A-Za-z0-9_]\.[A-Za-z]' "$kernel" || fail "$level emitted a dotted function name"
    echo "  $level: GPU library kernel emitted"
done
echo "ptx gpu library smoke OK"
