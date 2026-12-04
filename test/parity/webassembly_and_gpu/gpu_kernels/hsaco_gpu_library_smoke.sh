#!/usr/bin/env bash
# The standard library's GPU module must compile to an AMD GPU code object HIP
# can load: thread positions and math become instructions, a `BlockShared`
# global becomes the block's own memory, both barriers are present, and only
# the kernel is visible outside the code object. Kernels that keep fixed-size
# local arrays compile too, and optimized, they keep the arrays in registers
# rather than in scratch memory. Two kernels whose struct parameters share a
# short name must each take their own module's struct, and block-shared
# scratch whose length a named constant gives must keep it. Needs `ld.lld` and
# LLVM's `llvm-objdump` and `llvm-readelf`; skips when either is missing.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
SOURCE="$ROOT/test/repro/code_generation/gpu_and_host_targets/gpu_library_kernel.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/hsaco-gpu-library.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "hsaco gpu library smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

# LLVM's tools: on the PATH, or beside the llvm-config the build uses.
tool() {
    command -v "$1" 2>/dev/null && return
    local directory
    directory="$(llvm-config --bindir 2>/dev/null || true)"
    [[ -n "$directory" && -x "$directory/$1" ]] && { echo "$directory/$1"; return; }
    [[ -x "/opt/homebrew/opt/llvm/bin/$1" ]] && { echo "/opt/homebrew/opt/llvm/bin/$1"; return; }
    return 1
}
LINKER="${ELISA_LD_LLD:-$(tool ld.lld || true)}"
OBJDUMP="$(tool llvm-objdump || true)"
READELF="$(tool llvm-readelf || true)"
if [[ -z "$LINKER" || -z "$OBJDUMP" || -z "$READELF" ]]; then
    echo "hsaco gpu library smoke SKIP: needs ld.lld, llvm-objdump and llvm-readelf"
    exit 0
fi

for level in -O0 -O2; do
    kernel="$WORK/kernel$level.hsaco"
    ELISA_LD_LLD="$LINKER" "$STAGE1" "$level" -mcpu=gfx1200 -emit hsaco -o "$kernel" "$SOURCE" >"$WORK/compile.log" 2>&1 || {
        cat "$WORK/compile.log" >&2
        fail "$level did not compile"
    }
    "$OBJDUMP" -d --mcpu=gfx1200 "$kernel" >"$WORK/code.s"
    "$READELF" --notes --syms "$kernel" >"$WORK/notes.txt"
    grep -q '\.name: *squash$' "$WORK/notes.txt" || fail "$level did not describe the kernel"
    grep -q '\.group_segment_fixed_size: *1024$' "$WORK/notes.txt" || fail "$level did not place the BlockShared global in the block's memory"
    grep -q 'v_exp_f32' "$WORK/code.s" || fail "$level did not lower the exponential"
    grep -q 'v_log_f32' "$WORK/code.s" || fail "$level did not lower the logarithm"
    grep -q 'v_sqrt_f32' "$WORK/code.s" || fail "$level did not lower the square root"
    grep -q 's_barrier' "$WORK/code.s" || fail "$level did not lower the block barrier"
    grep -Eq '(global|flat)_atomic_add_u64' "$WORK/code.s" || fail "$level did not emit the grid barrier's atomic add"
    visible="$(awk '$5 == "GLOBAL" || $5 == "WEAK" { print $8 }' "$WORK/notes.txt" | sort -u | tr '\n' ' ')"
    [[ "$visible" == "squash squash.kd " ]] || fail "$level left more than the kernel visible: $visible"
    echo "  $level: GPU library kernel emitted"
done

for fixture in fixed_array_local fixed_array_returned; do
    for level in -O0 -O2; do
        kernel="$WORK/$fixture$level.hsaco"
        ELISA_LD_LLD="$LINKER" "$STAGE1" "$level" -mcpu=gfx1200 -emit hsaco -o "$kernel" "$ROOT/test/parity/fixtures/gpu/$fixture.elisa" >"$WORK/$fixture.log" 2>&1 || {
            cat "$WORK/$fixture.log" >&2
            fail "$fixture did not compile at $level"
        }
        "$READELF" --notes "$kernel" >"$WORK/$fixture.notes.txt"
        grep -q '\.name: *ahead_scan$' "$WORK/$fixture.notes.txt" || fail "$fixture did not describe its kernel at $level"
    done
    grep -q '\.private_segment_fixed_size: *0$' "$WORK/$fixture.notes.txt" || fail "$fixture keeps its fixed-size array in scratch memory at -O2"
    echo "  $fixture: fixed-size arrays kept in registers"
done

# `First::Call` is 8 bytes and `Second::Call` 12: each kernel's description must give its
# by-value parameter the size of the struct its own module declares.
fixture="$ROOT/test/parity/fixtures/gpu/same_short_struct_names.elisa"
for level in -O0 -O2; do
    ELISA_LD_LLD="$LINKER" "$STAGE1" "$level" -mcpu=gfx1200 -emit hsaco -o "$WORK/same_names.hsaco" "$fixture" >"$WORK/same_names.log" 2>&1 || {
        cat "$WORK/same_names.log" >&2
        fail "the same-short-name kernels did not compile at $level"
    }
    "$READELF" --notes "$WORK/same_names.hsaco" >"$WORK/same_names.txt"
    sizes="$(awk '/\.size:/ { size = $2 } /\.value_kind: *by_value/ { by_value = by_value " " size } /^ *\.name:/ { print $2 by_value; by_value = "" }' "$WORK/same_names.txt" | sort | tr '\n' ';')"
    [[ "$sizes" == "first 8;second 12;" ]] || fail "$level gave the struct parameters the wrong sizes: $sizes"
done
echo "  structs of the same short name kept apart"

# `BlockShared[array[f32, VALUES]]` with VALUES 64 is 256 bytes of the block's memory.
fixture="$ROOT/test/parity/fixtures/gpu/block_shared_named_length.elisa"
for level in -O0 -O2; do
    ELISA_LD_LLD="$LINKER" "$STAGE1" "$level" -mcpu=gfx1200 -emit hsaco -o "$WORK/named_length.hsaco" "$fixture" >"$WORK/named_length.log" 2>&1 || {
        cat "$WORK/named_length.log" >&2
        fail "the named-length scratch kernel did not compile at $level"
    }
    "$READELF" --notes "$WORK/named_length.hsaco" >"$WORK/named_length.txt"
    grep -q '\.group_segment_fixed_size: *256$' "$WORK/named_length.txt" || fail "$level did not give the scratch the length VALUES names"
done
echo "  a named constant gives block-shared scratch its length"
echo "hsaco gpu library smoke OK"
