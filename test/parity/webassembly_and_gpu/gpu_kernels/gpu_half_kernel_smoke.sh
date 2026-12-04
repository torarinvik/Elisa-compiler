#!/usr/bin/env bash
# Kernels that store f16 values must compile for every GPU, and convert between
# f32 and f16 in one instruction rounding to the nearest f16, ties to even. In
# Metal source an f16 is a `half`, `.f16()` is a conversion to `half`, and a
# float literal beside an f16 is written as the exact `half` it rounds to; a
# literal whose type the writer cannot tell is refused in a program with f16
# values, while one it can tell through another module's declarations is
# written. In PTX the narrowing is `cvt.rn.f16.f32` and the store is 16 bits
# wide. In an AMD code object the narrowing is `v_cvt_f16_f32`, or the mixed
# multiply that rounds the product to an f16 in the same instruction. Where the
# machine has a Metal GPU and a Swift compiler, the kernels must run and every
# value must come back as the nearest f16. The AMD part needs `ld.lld` and
# LLVM's `llvm-objdump` and `llvm-readelf`, and is skipped without them.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
SOURCE="$ROOT/test/repro/code_generation/gpu_and_host_targets/gpu_half_kernel.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/gpu-half-kernel.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "gpu half kernel smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

metal="$WORK/kernel.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$metal" "$SOURCE" >"$WORK/metal.log" 2>&1 || {
    cat "$WORK/metal.log" >&2
    fail "the kernels did not compile to Metal source"
}
wrote() { grep -qF -- "$1" "$metal" || fail "$2"; }
wrote '    half factor;' "the f16 field is not a half"
wrote 'kernel void narrow(const device float * source [[buffer(0)]], device half * destination [[buffer(1)]], constant uint &count [[buffer(2)]], constant float &scale [[buffer(3)]]' "the kernel does not take a buffer of halves"
wrote 'destination[index] = ((half)((source[index] * scale)));' "the narrowing is not a conversion to half"
wrote 'return (value * 0.0999755859375h);' "the literal beside an f16 is not the half nearest a tenth"
wrote '(((float)(Halves__tenth(source[index], elisa_launch))) * ((float)(plan.factor)))' "the widening is not a conversion to float"
echo "  Metal kernels emitted"

# Whether `0.5` is a half or a float here is not written down anywhere the writer reads.
printf 'include "std:gpu.elisa"\n\n@callconv(gpu_kernel)\ndef halve_entry(values: mutable f16&, count: u32) -> void:\n    index: u32 = Gpu::thread_in_grid()\n    limit = 0.5\n    if index < count:\n        values[index] <- values[index] * 0.5\n\nexport fn halve(values: mutable f16&, count: u32) -> void = halve_entry\n' >"$WORK/untyped.elisa"
if "$STAGE1" -emit msl -o "$WORK/untyped.metal" "$WORK/untyped.elisa" >"$WORK/untyped.log" 2>&1; then
    fail "a float literal of unknown type was accepted beside f16 values"
fi
grep -q "error: -emit msl cannot express a float literal whose type it cannot tell in a program with f16 values" "$WORK/untyped.log" || { cat "$WORK/untyped.log" >&2; fail "the refusal did not name the literal"; }
[[ ! -s "$WORK/untyped.metal" ]] || fail "a refused kernel still wrote Metal source"
echo "  float literal of unknown type refused"

# The writer tells a literal's type through a field whose struct another module
# declares, through an accumulator two loops declare with one type, and through a
# constant of a module declared inside another.
cat >"$WORK/reached.elisa" <<'ELISA'
include "std:gpu.elisa"

module Layout:
    public:
        struct Band:
            width: f32

        struct Plan:
            count: u32
            band: Band

module Scaling:
    public:
        def power_for(largest: f32) -> f32:
            raised: f32 = for doubling in 0..<8 |scale: f32 = 1.0| -> scale:
                scale <- 2.0 * scale if largest * scale < Limits::LOW else scale
            for halving in 0..<8 |scale: f32 = raised| -> scale:
                scale <- 0.5 * scale if largest * scale >= Limits::HIGH else scale

    private:
        const module Limits:
            LOW: f32 = 16384.0
            HIGH: f32 = 32768.0

@callconv(gpu_kernel)
def scaled_entry(source: f32&, destination: mutable f16&, plan: Layout::Plan) -> void:
    index: u32 = Gpu::thread_in_grid()
    if index < plan.count and plan.band.width > 0.0:
        destination[index] <- (source[index] * Scaling::power_for(source[index])).f16()

export fn scaled(source: f32&, destination: mutable f16&, plan: Layout::Plan) -> void = scaled_entry
ELISA
"$STAGE1" -Wnever-leak=strict -emit msl -o "$WORK/reached.metal" "$WORK/reached.elisa" >"$WORK/reached.log" 2>&1 || {
    cat "$WORK/reached.log" >&2
    fail "a literal whose type the declarations tell was refused"
}
grep -qF '(plan.band.width > 0.0f)' "$WORK/reached.metal" || fail "the literal beside a field of another module's struct is not a float"
grep -qF '(2.0f * scale)' "$WORK/reached.metal" || fail "the literal beside an accumulator two loops declare is not a float"
grep -qF 'constant float Scaling__Limits__LOW = 16384.0f;' "$WORK/reached.metal" || fail "the constant of a module inside another is not written under both modules' names"
echo "  literal types told through other modules' fields, repeated accumulators and nested modules"

if command -v swiftc >/dev/null 2>&1 && swiftc -O -o "$WORK/half_check" "$ROOT/test/parity/webassembly_and_gpu/gpu_kernels/msl_half_check.swift" >"$WORK/swift.log" 2>&1; then
    status=0
    "$WORK/half_check" "$metal" >"$WORK/device.log" 2>&1 || status=$?
    if [[ "$status" == 2 ]]; then
        echo "  no Metal GPU: device run skipped"
    else
        [[ "$status" == 0 ]] || { cat "$WORK/device.log" >&2; fail "the Metal GPU did not compute the nearest f16"; }
        grep -qx 'every value narrowed to the nearest f16' "$WORK/device.log" || fail "the Metal GPU did not narrow"
        grep -qx 'every value widened from one f16 product' "$WORK/device.log" || fail "the Metal GPU did not widen"
        echo "  the Metal GPU narrows to the nearest f16 and multiplies in f16"
    fi
else
    echo "  no Swift compiler with Metal: device run skipped"
fi

for level in -O0 -O2; do
    kernel="$WORK/kernel$level.ptx"
    "$STAGE1" "$level" -mcpu=sm_75 -emit ptx -o "$kernel" "$SOURCE" >"$WORK/ptx.log" 2>&1 || {
        cat "$WORK/ptx.log" >&2
        fail "$level did not compile to PTX"
    }
    grep -q '^\.visible \.entry narrow(' "$kernel" || fail "$level did not emit the narrowing PTX kernel"
    grep -q '^\.visible \.entry widen(' "$kernel" || fail "$level did not emit the widening PTX kernel"
    grep -q 'cvt\.rn\.f16\.f32' "$kernel" || fail "$level does not narrow with cvt.rn.f16.f32"
    grep -q 'cvt\.f32\.f16' "$kernel" || fail "$level does not widen with cvt.f32.f16"
    grep -q 'mul\.rn\.f16.*0x2E66' "$kernel" || grep -q 'mov\.b16.*0x2E66' "$kernel" || fail "$level does not multiply by the f16 nearest a tenth"
    echo "  $level: PTX kernels emitted"
done
grep -q 'st\.global\.b16' "$WORK/kernel-O2.ptx" || fail "the optimized PTX kernel does not store 16 bits to global memory"
grep -q 'mul\.rn\.f16' "$WORK/kernel-O2.ptx" || fail "the optimized PTX kernel does not multiply in f16"
echo "  the optimized PTX kernel stores halves to global memory"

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
DISASSEMBLER="$(tool llvm-objdump || true)"
READELF="$(tool llvm-readelf || true)"
if [[ -z "$LINKER" || -z "$DISASSEMBLER" || -z "$READELF" ]]; then
    echo "  AMD code object skipped: needs ld.lld, llvm-objdump and llvm-readelf"
    echo "gpu half kernel smoke OK"
    exit 0
fi
for level in -O0 -O2; do
    kernel="$WORK/kernel$level.hsaco"
    ELISA_LD_LLD="$LINKER" "$STAGE1" "$level" -mcpu=gfx1200 -emit hsaco -o "$kernel" "$SOURCE" >"$WORK/hsaco.log" 2>&1 || {
        cat "$WORK/hsaco.log" >&2
        fail "$level did not compile to an AMD code object"
    }
    "$READELF" --notes "$kernel" >"$WORK/notes.txt"
    grep -q '\.name: *narrow$' "$WORK/notes.txt" || fail "$level did not describe the narrowing AMD kernel"
    grep -q '\.name: *widen$' "$WORK/notes.txt" || fail "$level did not describe the widening AMD kernel"
    "$DISASSEMBLER" -d --mcpu=gfx1200 "$kernel" >"$WORK/code.txt"
    grep -Eq 'v_cvt_f16_f32|v_fma_mixlo_f16' "$WORK/code.txt" || fail "$level does not narrow to f16 in one instruction"
    grep -Eq '(global|flat)_store_b16' "$WORK/code.txt" || fail "$level does not store 16 bits"
    grep -q 'v_mul_f16' "$WORK/code.txt" || fail "$level does not multiply in f16"
    echo "  $level: AMD code object emitted"
done
echo "gpu half kernel smoke OK"
