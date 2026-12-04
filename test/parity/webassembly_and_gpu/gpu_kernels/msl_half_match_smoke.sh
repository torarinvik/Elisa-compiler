#!/usr/bin/env bash
# In Metal source a float literal is written in the type of the value it
# meets, and a program with f16 values refuses one whose type the writer
# cannot tell. Enums and `match` must hand their types on: a literal that a
# variant carries is written in the type its value is declared with, a
# `match` that is a value passes the type it meets to the value of each arm,
# and a local an arm declares types the literals beside it. A value an arm's
# pattern names is one more declaration of its name, so a literal beside a
# name it shares with a parameter of another type never takes the
# parameter's type. Where the machine has a Metal GPU and a Swift compiler,
# the source must compile on it.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
SOURCE="$ROOT/test/repro/code_generation/gpu_and_host_targets/msl_half_match.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/msl-half-match.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "msl half match smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

metal="$WORK/kernel.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$metal" "$SOURCE" >"$WORK/metal.log" 2>&1 || {
    cat "$WORK/metal.log" >&2
    fail "the kernel did not compile to Metal source"
}
wrote() { grep -qF -- "$1" "$metal" || fail "$2"; }
wrote '.Damped__rate = 0.0999755859375h}' "the literal an f16 value of a variant carries is not the half nearest a tenth"
wrote '.Wide__rate = 0.1f}' "the literal an f32 value of a variant carries is not a float"
wrote '(1.099609375h)' "the arm of a match that meets an f16 is not the half nearest its literal"
wrote '(narrowed < 0.300048828125h)' "the literal compared with a local an arm declares is not the half nearest it"
wrote '(narrowed * 0.7001953125h)' "the value of an arm with several statements is not the half nearest its literal"
echo "  Metal kernel emitted"

# The arm's `rate` is the f16 its variant carries, not the f32 parameter of the same name: `0.1` is not a float.
printf 'include "std:gpu.elisa"\n\nenum Gain:\n    Unit\n    Damped(rate: f16)\n\ndef factor_of(gain: Gain, rate: f32) -> f16:\n    match gain:\n        Gain.Unit: rate.f16()\n        Gain.Damped(rate): rate * 0.1\n\n@callconv(gpu_kernel)\ndef gain_entry(values: mutable f16&, count: u32) -> void:\n    place: u32 = Gpu::thread_in_grid()\n    if place < count:\n        values[place] <- values[place] * factor_of(Gain.Damped(rate: values[place]), 0.5)\n\nexport fn gain(values: mutable f16&, count: u32) -> void = gain_entry\n' >"$WORK/shadowed.elisa"
"$STAGE1" -emit msl -o "$WORK/shadowed.metal" "$WORK/shadowed.elisa" >"$WORK/shadowed.log" 2>&1 || {
    cat "$WORK/shadowed.log" >&2
    fail "the kernel whose arm names a value after a parameter did not compile to Metal source"
}
grep -qF 'return (rate * 0.0999755859375h);' "$WORK/shadowed.metal" || fail "a literal beside a value an arm's pattern names took the type of a parameter of the same name"
echo "  literal beside a value a pattern names after a parameter takes the type it meets"

if command -v swiftc >/dev/null 2>&1 && swiftc -O -o "$WORK/device_check" "$ROOT/test/parity/webassembly_and_gpu/gpu_kernels/msl_device_check.swift" >"$WORK/swift.log" 2>&1; then
    status=0
    "$WORK/device_check" "$metal" >"$WORK/device.log" 2>&1 || status=$?
    if [[ "$status" == 2 ]]; then
        echo "  no Metal GPU: device compile skipped"
    else
        [[ "$status" == 0 ]] || { cat "$WORK/device.log" >&2; fail "the Metal GPU did not compile the source"; }
        grep -qx 'gain' "$WORK/device.log" || { cat "$WORK/device.log" >&2; fail "the compiled library has no kernel gain"; }
        echo "  the Metal GPU compiles the kernel"
    fi
else
    echo "  no Swift compiler with Metal: device compile skipped"
fi
echo "msl half match smoke OK"
