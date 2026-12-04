#!/usr/bin/env bash
# A kernel whose choices are enums must compile for every GPU. In Metal source
# an enum without carried values is the integer that backs it with a constant
# for each variant, an enum with carried values is a struct, and a `match`
# compares the value it reads once and reads the values a variant carries. In
# PTX and in an AMD code object the optimized kernel is one function that
# calls nothing. Where the machine has a Metal GPU and a Swift compiler, the
# kernel must run and every thread must take the step of its place. The AMD
# part needs `ld.lld` and LLVM's `llvm-readelf`, and is skipped without them.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
SOURCE="$ROOT/test/repro/code_generation/gpu_and_host_targets/gpu_enum_kernel.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/gpu-enum-kernel.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "gpu enum kernel smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

metal="$WORK/kernel.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$metal" "$SOURCE" >"$WORK/metal.log" 2>&1 || {
    cat "$WORK/metal.log" >&2
    fail "the kernel did not compile to Metal source"
}
wrote() { grep -qF -- "$1" "$metal" || fail "$2"; }
wrote '    uint scaling;' "the enum field is not the integer that backs its enum"
wrote 'constant uint Scaling__Damped = 0;' "the variant with a value is not a constant of that value"
wrote 'constant uint Steps__Parity__Odd = (Steps__Parity__Even + 1);' "the variant without a value is not one more than the variant before it"
wrote 'static uint Steps__part_of(uint place, Plan plan' "the function that returns an enum does not return its integer"
wrote '((uint)((place % 2)))' "the conversion to an enum is not one to its integer"
wrote 'struct Steps__Step {' "the enum that carries values is not a struct"
wrote '    float Bounded__bound;' "the struct has no field for a value its variant carries"
wrote 'auto elisa_matched = plan.scaling;' "the match does not read its value once"
wrote 'if (elisa_matched == Scaling__Damped) {' "the arm of a variant does not compare with its constant"
wrote '(elisa_matched == 0) ? (Steps__Step{.variant = Steps__Step__Whole}) : ' "the match that is a value is not a chain of conditional expressions"
wrote '(elisa_matched == 1 || elisa_matched == 2) ? ' "the arm of two alternatives does not compare with each"
wrote '(elisa_matched >= 3 && elisa_matched < 8) ? ' "the arm of a range does not compare with its ends"
wrote '((elisa_matched >= 8 && elisa_matched < 1024) && ((Steps__parity_of(' "the guarded arm does not test its guard"
wrote 'Steps__Step{.variant = Steps__Step__Bounded, .Bounded__rate = ' "the variant is not built with the values it carries"
wrote '} else if (elisa_matched.variant == Steps__Step__Scaled) {' "the arm of a variant that carries values does not compare the struct's variant"
wrote 'auto rate = elisa_matched.Scaled__rate;' "the arm does not read the value its pattern names"
wrote '} else if (elisa_matched == Steps__Part__Outside) {' "the last arm of a match that yields nothing does not compare"
echo "  Metal kernel emitted"

# Metal source has no form for a guard that reads the values its arm's variant carries.
printf 'include "std:gpu.elisa"\n\nenum Step:\n    Whole\n    Scaled(rate: f32)\n\ndef taken(value: f32, step: Step) -> f32:\n    match step:\n        Step.Scaled(rate) if rate > 1.0: value\n        Step.Scaled(rate): value * rate\n        Step.Whole: value\n\n@callconv(gpu_kernel)\ndef scale_entry(values: mutable f32&, rate: f32) -> void:\n    values[0] <- taken(values[0], Step.Scaled(rate: rate))\n\nexport fn scale(values: mutable f32&, rate: f32) -> void = scale_entry\n' >"$WORK/guarded.elisa"
if "$STAGE1" -emit msl -o "$WORK/guarded.metal" "$WORK/guarded.elisa" >"$WORK/guarded.log" 2>&1; then
    fail "a guard that reads a carried value was accepted"
fi
grep -q "error: -emit msl cannot express a guard on an arm that names a variant's values" "$WORK/guarded.log" || { cat "$WORK/guarded.log" >&2; fail "the refusal did not name the guard"; }
[[ ! -s "$WORK/guarded.metal" ]] || fail "a refused kernel still wrote Metal source"
echo "  guard that reads a carried value refused"

if command -v swiftc >/dev/null 2>&1 && swiftc -O -o "$WORK/device_check" "$ROOT/test/parity/webassembly_and_gpu/gpu_kernels/msl_device_check.swift" >"$WORK/swift.log" 2>&1; then
    status=0
    "$WORK/device_check" "$metal" scale >"$WORK/device.log" 2>&1 || status=$?
    if [[ "$status" == 2 ]]; then
        echo "  no Metal GPU: device run skipped"
    else
        [[ "$status" == 0 ]] || { cat "$WORK/device.log" >&2; fail "the Metal GPU did not run the kernel as written"; }
        grep -qx 'every thread took the step of its place' "$WORK/device.log" || { cat "$WORK/device.log" >&2; fail "the Metal GPU's threads did not take their steps"; }
        echo "  the Metal GPU runs the kernel, and every thread takes the step of its place"
    fi
else
    echo "  no Swift compiler with Metal: device run skipped"
fi

for level in -O0 -O2; do
    kernel="$WORK/kernel$level.ptx"
    "$STAGE1" "$level" -mcpu=sm_80 -emit ptx -o "$kernel" "$SOURCE" >"$WORK/ptx.log" 2>&1 || {
        cat "$WORK/ptx.log" >&2
        fail "$level did not compile to PTX"
    }
    grep -q '^\.visible \.entry scale(' "$kernel" || fail "$level did not emit the PTX kernel entry"
    ! grep -Eq '^\.visible \.(func|global)' "$kernel" || fail "$level left a helper visible outside the PTX module"
    echo "  $level: PTX kernel emitted"
done
! grep -Eq '^[[:space:]]*call' "$WORK/kernel-O2.ptx" || fail "the optimized PTX kernel still calls a function"
! grep -Eq '^\.func' "$WORK/kernel-O2.ptx" || fail "the optimized PTX module keeps a function beside its kernel"
echo "  the optimized PTX kernel calls nothing"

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
READELF="$(tool llvm-readelf || true)"
if [[ -z "$LINKER" || -z "$READELF" ]]; then
    echo "  AMD code object skipped: needs ld.lld and llvm-readelf"
    echo "gpu enum kernel smoke OK"
    exit 0
fi
for level in -O0 -O2; do
    kernel="$WORK/kernel$level.hsaco"
    ELISA_LD_LLD="$LINKER" "$STAGE1" "$level" -mcpu=gfx1200 -emit hsaco -o "$kernel" "$SOURCE" >"$WORK/hsaco.log" 2>&1 || {
        cat "$WORK/hsaco.log" >&2
        fail "$level did not compile to an AMD code object"
    }
    "$READELF" --notes --syms "$kernel" >"$WORK/notes.txt"
    grep -q '\.name: *scale$' "$WORK/notes.txt" || fail "$level did not describe the AMD kernel"
    visible="$(awk '$5 == "GLOBAL" || $5 == "WEAK" { print $8 }' "$WORK/notes.txt" | sort -u | tr '\n' ' ')"
    [[ "$visible" == "scale scale.kd " ]] || fail "$level left more than the AMD kernel visible: $visible"
    echo "  $level: AMD code object emitted"
done
functions="$(awk '$4 == "FUNC" { print $8 }' "$WORK/notes.txt" | sort -u | tr '\n' ' ')"
[[ "$functions" == "scale " ]] || fail "the optimized AMD code object keeps a function beside its kernel: $functions"
echo "  the optimized AMD kernel calls nothing"
echo "gpu enum kernel smoke OK"
