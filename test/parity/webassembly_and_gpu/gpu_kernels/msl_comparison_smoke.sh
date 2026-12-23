#!/usr/bin/env bash
# A comparison of a signed with an unsigned whole number says what is true of the two values, also
# in Metal source, where C++'s rule would give -1 the unsigned type. Numbers of at most 32 bits are
# compared as `long`; beside a `ulong` the sign is tested, and each operand is written once. A
# comparison that loses no sign is written as it is. Where the machine has a Metal GPU and a Swift
# compiler, the source must compile on it.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/msl-comparison.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "msl comparison smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

metal="$WORK/kernel.metal"
"$STAGE1" -emit msl -o "$metal" "$ROOT/test/parity/fixtures/msl/integers_of_two_signs.elisa" >"$WORK/metal.log" 2>&1 || {
    cat "$WORK/metal.log" >&2
    fail "the kernel did not compile to Metal source"
}
wrote() { grep -qF -- "$1" "$metal" || { cat "$metal" >&2; fail "$2"; }; }
wrote '((long)place < (long)bounds.count)' "an int is compared with a uint as a uint"
wrote '(({ auto elisa_left = bounds.length; auto elisa_right = bounds.before; elisa_right < 0 || (ulong)elisa_left > (ulong)elisa_right; }))' "a long after a ulong has no test of its sign"
wrote '(({ auto elisa_left = bounds.before; auto elisa_right = bounds.length; elisa_left >= 0 && (ulong)elisa_left == (ulong)elisa_right; }))' "a long equals the ulong with the same bits"
wrote '(bounds.before > place)' "two signed numbers are not compared as they are"
wrote '(index < bounds.count)' "two unsigned numbers are not compared as they are"

if command -v swiftc >/dev/null 2>&1 && swiftc -O -o "$WORK/device_check" "$ROOT/test/parity/webassembly_and_gpu/gpu_kernels/msl_device_check.swift" >"$WORK/swift.log" 2>&1; then
    status=0
    "$WORK/device_check" "$metal" >"$WORK/device.log" 2>&1 || status=$?
    if [[ "$status" == 2 ]]; then
        echo "  no Metal GPU: device compile skipped"
    else
        [[ "$status" == 0 ]] || { cat "$WORK/device.log" >&2; fail "the Metal GPU did not compile the source"; }
        echo "  the Metal GPU compiles the kernel"
    fi
else
    echo "  no Swift compiler with Metal: device compile skipped"
fi
echo "msl comparison smoke OK"
