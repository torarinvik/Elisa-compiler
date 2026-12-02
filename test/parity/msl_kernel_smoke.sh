#!/usr/bin/env bash
# `-emit msl` must write Metal Shading Language in which an exported
# `@callconv(gpu_kernel)` function is a kernel, each parameter is bound at the
# buffer of its position, a struct parameter is read from its buffer, and the
# block barrier is a threadgroup barrier. What Metal cannot express must be
# refused. Where the machine has a Metal GPU and a Swift compiler, the GPU's own
# compiler must accept the source.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
SOURCE="$ROOT/test/repro/msl_kernel.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/msl-kernel.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "msl kernel smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

kernel="$WORK/kernel.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$kernel" "$SOURCE" >"$WORK/compile.log" 2>&1 || {
    cat "$WORK/compile.log" >&2
    fail "the kernel did not compile"
}
grep -q '^kernel void relax(device float \* values \[\[buffer(0)\]\], device float \* totals \[\[buffer(1)\]\], constant Plan &plan \[\[buffer(2)\]\]' "$kernel" || fail "the kernel's parameters are not bound at their buffers"
grep -q '^struct Plan {' "$kernel" || fail "the struct parameter's type was not written"
grep -q '^constant float DAMPING = 0.5f;' "$kernel" || fail "the constant was not written"
grep -q 'threadgroup_barrier(mem_flags::mem_device)' "$kernel" || fail "the block barrier is not a threadgroup barrier"
grep -q '^static float Relaxation__step(' "$kernel" || fail "the module's function was not written under its module's name"
grep -q 'thread_position_in_threadgroup' "$kernel" || fail "the kernel does not learn its thread's position"
echo "  Metal kernel emitted"

# Metal has no double precision, so a kernel that uses it is refused by name.
printf 'include "std:gpu.elisa"\n\n@callconv(gpu_kernel)\ndef widen_entry(values: mutable f32&, totals: mutable f64&) -> void:\n    totals[0] <- values[0].f64()\n\nexport fn widen(values: mutable f32&, totals: mutable f64&) -> void = widen_entry\n' >"$WORK/double.elisa"
if "$STAGE1" -emit msl -o "$WORK/double.metal" "$WORK/double.elisa" >"$WORK/double.log" 2>&1; then
    fail "a kernel that uses double precision was accepted"
fi
grep -q 'error: -emit msl cannot express the type `f64`' "$WORK/double.log" || fail "the refusal did not name the type"
[[ ! -s "$WORK/double.metal" ]] || fail "a refused kernel still wrote Metal source"
echo "  double precision refused"

# A program with no kernel has nothing to write.
printf 'def twice(value: i32) -> i32:\n    return value + value\n\nexport fn twice_exported(value: i32) -> i32 = twice\n' >"$WORK/host.elisa"
if "$STAGE1" -emit msl -o "$WORK/host.metal" "$WORK/host.elisa" >"$WORK/host.log" 2>&1; then
    fail "a program without a kernel was accepted"
fi
grep -q 'exports no function marked @callconv(gpu_kernel)' "$WORK/host.log" || fail "the refusal did not say that a kernel is missing"
echo "  program without a kernel refused"

if command -v swiftc >/dev/null 2>&1 && swiftc -O -o "$WORK/device_check" "$ROOT/test/parity/msl_device_check.swift" >"$WORK/swift.log" 2>&1; then
    status=0
    "$WORK/device_check" "$kernel" >"$WORK/device.log" 2>&1 || status=$?
    if [[ "$status" == 2 ]]; then
        echo "  no Metal GPU: device compile skipped"
    else
        [[ "$status" == 0 ]] || { cat "$WORK/device.log" >&2; fail "the GPU's compiler refused the source"; }
        grep -qx 'relax' "$WORK/device.log" || fail "the GPU's compiler found no kernel named relax"
        echo "  the GPU's compiler accepts the source"
    fi
else
    echo "  no Swift compiler with Metal: device compile skipped"
fi
echo "msl kernel smoke OK"
