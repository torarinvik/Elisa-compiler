#!/usr/bin/env bash
# `-emit ptx` must write NVIDIA PTX in which an exported `@callconv(ptx_kernel)`
# function is a kernel entry point, a fixed-signature intrinsic keeps its name, a
# struct parameter is passed by value, and standard library atomics become
# device-scoped atomic instructions. Constants are reached through a path three
# modules deep and through a path written from inside the enclosing module. Two
# kernels whose struct parameters share a short name each take their own
# module's struct, and block-shared scratch takes its length from a named
# constant. A short loop that indexes fixed-size local arrays with its counter is unrolled, so
# the arrays stay in registers and the kernel keeps no local memory. Code that
# needs the runtime must be refused.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
SOURCE="$ROOT/test/repro/code_generation/gpu_and_host_targets/ptx_kernel.elisa"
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
    grep -q '\.param \.align 4 \.b8 relax_param_2\[12\]' "$kernel" || fail "$level did not pass the struct by value"
    grep -Eq 'atom\.acq_rel\.gpu\.(global\.)?add' "$kernel" || fail "$level did not emit a device-scoped atomic add"
    echo "  $level: PTX kernel entry emitted"
done

# Each fixture stores one constant at a slot another constant names, so the store the
# optimized kernel keeps shows that both resolved. Each entry lists the fixture, then
# the store's byte offset and the stored float's bits.
for entry in "const_three_modules_deep:8 1048576000" "const_path_from_enclosing_module:12 1061158912"; do
    fixture="${entry%%:*}"
    expected="${entry#*:}"
    for level in -O0 -O2; do
        kernel="$WORK/$fixture$level.ptx"
        "$STAGE1" "$level" -mcpu=sm_80 -emit ptx -o "$kernel" "$ROOT/test/parity/fixtures/gpu/$fixture.elisa" >"$WORK/$fixture.log" 2>&1 || {
            cat "$WORK/$fixture.log" >&2
            fail "$fixture did not compile at $level"
        }
        grep -q '^\.visible \.entry fill_values(' "$kernel" || fail "$fixture did not emit its kernel entry at $level"
    done
    grep -q "st\.global\.b32[[:space:]]*\[%rd[0-9]*+${expected% *}\], ${expected#* };" "$WORK/$fixture-O2.ptx" || fail "$fixture did not store its constant at its slot"
    echo "  $fixture: constants reached"
done

# `First::Call` is 8 bytes and `Second::Call` 12, so each kernel's parameter takes the size
# of the struct its own module declares, and `second` reads the third field 8 bytes in.
fixture=same_short_struct_names
for level in -O0 -O2; do
    kernel="$WORK/$fixture$level.ptx"
    "$STAGE1" "$level" -mcpu=sm_75 -emit ptx -o "$kernel" "$ROOT/test/parity/fixtures/gpu/$fixture.elisa" >"$WORK/$fixture.log" 2>&1 || {
        cat "$WORK/$fixture.log" >&2
        fail "$fixture did not compile at $level"
    }
    grep -q '\.param \.align 4 \.b8 first_param_1\[8\]' "$kernel" || fail "first did not take First::Call at $level"
    grep -q '\.param \.align 4 \.b8 second_param_1\[12\]' "$kernel" || fail "second did not take Second::Call at $level"
done
grep -q 'ld\.param\.b32[[:space:]]*%r[0-9]*, \[second_param_1+8\];' "$WORK/$fixture-O2.ptx" || fail "second did not read its third field"
echo "  structs of the same short name kept apart"

# `BlockShared[array[f32, VALUES]]` with VALUES 64 is 256 bytes of the block's memory.
fixture=block_shared_named_length
for level in -O0 -O2; do
    kernel="$WORK/$fixture$level.ptx"
    "$STAGE1" "$level" -mcpu=sm_75 -emit ptx -o "$kernel" "$ROOT/test/parity/fixtures/gpu/$fixture.elisa" >"$WORK/$fixture.log" 2>&1 || {
        cat "$WORK/$fixture.log" >&2
        fail "$fixture did not compile at $level"
    }
    grep -Eq '\.shared \.align [0-9]+ \.b8 BlockScratch_\$_scratch\[256\];' "$kernel" || fail "$fixture did not give its scratch the length VALUES names at $level"
done
echo "  a named constant gives block-shared scratch its length"

# The loop's counter indexes two arrays bound from calls that return them, past a call and
# a guarded store, which LLVM's own threshold leaves rolled; the arrays then sit in local memory.
loop_kernel="$WORK/array_indexing_loop.ptx"
"$STAGE1" -O2 -foverflow=wrap -mcpu=sm_75 -emit ptx -o "$loop_kernel" "$ROOT/test/parity/fixtures/gpu/array_indexing_loop.elisa" >"$WORK/array_loop.log" 2>&1 || {
    cat "$WORK/array_loop.log" >&2
    fail "the array-indexing loop did not compile"
}
grep -q '^\.visible \.entry reverse_scan(' "$loop_kernel" || fail "the array-indexing loop's kernel entry is missing"
! grep -q '\.local' "$loop_kernel" || fail "an array-indexing loop left its arrays in a local depot"
echo "  array-indexing loops unrolled, their arrays in registers"

# A kernel that needs the runtime is refused at compile time, naming what it called.
printf '@callconv(ptx_kernel)\ndef scaled_entry(values: mutable f32&, count: u32) -> void:\n    region scratch:\n        doubled: darray[f32] = [values[index] * 2.0 for index in 0..<count]\n        values[0] <- doubled[0]\n\nexport fn scaled(values: mutable f32&, count: u32) -> void = scaled_entry\n' >"$WORK/runtime.elisa"
if "$STAGE1" -O2 -emit ptx -o "$WORK/runtime.ptx" "$WORK/runtime.elisa" >"$WORK/runtime.log" 2>&1; then
    fail "a kernel that allocates was accepted"
fi
grep -q 'arena_alloc' "$WORK/runtime.log" || fail "the refusal did not name the runtime function"
[[ ! -e "$WORK/runtime.ptx" ]] || fail "a refused kernel still wrote PTX"
echo "  runtime use refused"

# The code generator reports an operation the target cannot lower as a diagnostic
# and carries on. The compile must fail and leave no PTX behind.
printf '@intrinsic("llvm.stacksave")\nextern stack_position() -> void&\n\n@callconv(ptx_kernel)\ndef saved_entry(positions: mutable uintptr&) -> void:\n    positions[0] <- stack_position().cast[uintptr]\n\nexport fn saved(positions: mutable uintptr&) -> void = saved_entry\n' >"$WORK/unsupported.elisa"
if "$STAGE1" -O2 -mcpu=sm_50 -emit ptx -o "$WORK/unsupported.ptx" "$WORK/unsupported.elisa" >"$WORK/unsupported.log" 2>&1; then
    fail "a kernel the target cannot lower was accepted"
fi
grep -q '^error: .*stacksave' "$WORK/unsupported.log" || fail "the code generator's error was not reported"
[[ ! -e "$WORK/unsupported.ptx" ]] || fail "a failed code generation still wrote PTX"
echo "  code generator error fails the compile"

# A standard library outside the compiler's installation is the atomic API as much as
# the installed one. Run from a place with no standard library beside it, the compiler
# must still turn the library's atomic operations into device-scoped atomic
# instructions rather than compile their plain bodies, which race.
mkdir -p "$WORK/elsewhere"
cp "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" "$WORK/elsewhere/elisac-stage1"
ELISA_ALLOW_STALE_STAGE1=1 ELISA_STAGE1_BIN="$WORK/elsewhere/elisac-stage1" "$STAGE1" -O2 -mcpu=sm_80 -emit ptx -o "$WORK/elsewhere.ptx" "$SOURCE" >"$WORK/elsewhere.log" 2>&1 || {
    cat "$WORK/elsewhere.log" >&2
    fail "atomics from a standard library outside the installation were refused"
}
grep -Eq 'atom\.acq_rel\.gpu\.(global\.)?add' "$WORK/elsewhere.ptx" || fail "atomics from a standard library outside the installation compiled as plain reads and writes"
echo "  atomics from a standard library outside the installation stay atomic"

# The marker is a no-op off the GPU, so kernel sources stay checkable on the host.
printf '@callconv(ptx_kernel)\ndef twice(value: i32) -> i32:\n    return value + value\n\nexport fn twice_exported(value: i32) -> i32 = twice\n' >"$WORK/host.elisa"
"$STAGE1" -emit llvm -o "$WORK/host.ll" "$WORK/host.elisa" >"$WORK/host.log" 2>&1 || { cat "$WORK/host.log" >&2; fail "host build rejected the marker"; }
! grep -q 'ptx_kernel' "$WORK/host.ll" || fail "host build applied the kernel convention"

# A host object of a kernel that calls NVIDIA GPU intrinsics is refused with an error that names
# them, where LLVM's code generator used to abort the compiler ("Cannot select"); its LLVM text
# still holds the calls as written.
if "$STAGE1" -o "$WORK/kernel_on_host.o" "$SOURCE" >"$WORK/kernel_on_host.log" 2>&1; then
    fail "a host object of a kernel calling GPU intrinsics was accepted"
else
    status=$?
fi
[[ "$status" == 1 ]] || { cat "$WORK/kernel_on_host.log" >&2; fail "a host object of a GPU kernel exited $status, not 1"; }
grep -q '^  llvm\.nvvm\.read\.ptx\.sreg\.ntid\.x$' "$WORK/kernel_on_host.log" || fail "the refusal did not name the GPU intrinsic"
"$STAGE1" -emit llvm -o "$WORK/kernel_on_host.ll" "$SOURCE" >"$WORK/kernel_on_host_text.log" 2>&1 || fail "the LLVM text of a GPU kernel was refused on the host"
grep -q 'llvm\.nvvm\.read\.ptx\.sreg\.ntid\.x' "$WORK/kernel_on_host.ll" || fail "the LLVM text lost the GPU intrinsic"
echo "  GPU intrinsics refused in a host object"
echo "ptx kernel smoke OK"
