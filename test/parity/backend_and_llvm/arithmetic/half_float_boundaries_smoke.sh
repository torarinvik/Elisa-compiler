#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# An f16 crossing out of a program. A scalar f16 is a C `_Float16`: both
# compilers must pass it in the C ABI, declare it so in the C header, and agree
# with a C caller on every rounded value. An aggregate holding an f16 has no C
# ABI the compilers model outside a GPU kernel, so both must refuse to export
# one. A Python extension has no conversion for f16 and must refuse it by name.
# WebAssembly has no f16 instructions: an export must not take or return one,
# and inside a module LLVM converts through functions the generated loader
# supplies, so a module must round like the native code.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
WORK="$(mktemp -d "${TMPDIR:-/tmp}/half-float-boundaries.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "half float boundaries smoke FAIL: $1" >&2; exit 1; }
[[ -x "$STAGE0" ]] || fail "no stage0 compiler at $STAGE0 (set ELISACORE_BIN)"
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

cat >"$WORK/scalar.elisa" <<'ELISA'
def narrowed(value: f32) -> f16:
    value.f16()

def widened(value: f16) -> f32:
    value.f32()

def doubled(value: f16) -> f16:
    value * 2.0

export fn narrow_value(value: f32) -> f16 = narrowed
export fn widen_value(value: f16) -> f32 = widened
export fn double_value(value: f16) -> f16 = doubled
ELISA
cat >"$WORK/caller.c" <<'C'
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include "scalar.h"
static unsigned bits(_Float16 value) { uint16_t raw; memcpy(&raw, &value, 2); return raw; }
int main(void) {
    const float inputs[] = {1.0f, 65504.0f, 70000.0f, -70000.0f, 1e-8f, -0.5f, 0.1f, 1e-7f, 2049.0f, 2051.0f};
    const unsigned expected[] = {0x3c00, 0x7bff, 0x7c00, 0xfc00, 0x0000, 0xb800, 0x2e66, 0x0002, 0x6800, 0x6802};
    for (int i = 0; i < 10; i++) {
        unsigned got = bits(narrow_value(inputs[i]));
        if (got != expected[i]) { printf("%g narrowed to 0x%04x, not 0x%04x\n", inputs[i], got, expected[i]); return 1; }
    }
    if (widen_value((_Float16)0.1f) != 0.0999755859375f) { puts("0.1 did not widen exactly"); return 2; }
    if (widen_value(double_value((_Float16)40000.0f)) != __builtin_inff()) { puts("doubling 40000 did not overflow"); return 3; }
    puts("a C caller agrees on every f16");
    return 0;
}
C
for stage in 0 1; do
    if [[ "$stage" == 0 ]]; then compiler=("$STAGE0"); runtime=(); else compiler=(bash "$STAGE1"); runtime=("$ROOT/build/runtime/elisacore_runtime.o"); fi
    "${compiler[@]}" -emit obj -o "$WORK/scalar$stage.o" "$WORK/scalar.elisa" || fail "stage$stage did not export scalar f16 functions"
    "${compiler[@]}" -emit header -o "$WORK/scalar$stage.h" "$WORK/scalar.elisa" || fail "stage$stage wrote no C header"
    grep -q '^_Float16 narrow_value(float arg0);' "$WORK/scalar$stage.h" || fail "stage$stage did not declare an f16 as _Float16"
    cp "$WORK/scalar$stage.h" "$WORK/scalar.h"
    clang -o "$WORK/caller$stage" "$WORK/caller.c" "$WORK/scalar$stage.o" ${runtime[@]+"${runtime[@]}"} || fail "the C caller did not link against stage$stage"
    "$WORK/caller$stage" >"$WORK/caller$stage.log" || { cat "$WORK/caller$stage.log" >&2; fail "a C caller disagrees with stage$stage"; }
done
cmp -s "$WORK/scalar0.h" "$WORK/scalar1.h" || fail "the compilers wrote different C headers"
echo "  scalar f16 crosses the C ABI as _Float16 in both compilers"

cat >"$WORK/pair.elisa" <<'ELISA'
struct Pair:
    count: u32
    factor: f16

def scaled(pair: Pair) -> f32:
    pair.factor.f32() * pair.count.f32()

export fn scale_pair(pair: Pair) -> f32 = scaled
ELISA
if "$STAGE0" -emit obj -o "$WORK/pair0.o" "$WORK/pair.elisa" >"$WORK/pair0.log" 2>&1; then
    fail "stage0 exported an aggregate holding an f16"
fi
grep -q 'export func "scale_pair" is not C-ABI-compatible' "$WORK/pair0.log" || { cat "$WORK/pair0.log" >&2; fail "stage0's refusal did not name the export"; }
if bash "$STAGE1" -emit obj -o "$WORK/pair1.o" "$WORK/pair.elisa" >"$WORK/pair1.log" 2>&1; then
    fail "stage1 exported an aggregate holding an f16"
fi
grep -q 'scale_pair (an aggregate holding an f16 has no C ABI here outside a GPU kernel)' "$WORK/pair1.log" || { cat "$WORK/pair1.log" >&2; fail "stage1's refusal did not name the export"; }
[[ ! -s "$WORK/pair1.o" ]] || fail "stage1 wrote an object for a refused export"
echo "  aggregate holding an f16 refused at a CPU export by both compilers"

cat >"$WORK/python.elisa" <<'ELISA'
def halved(value: f16) -> f16:
    value * 0.5

export pymodule halves:
    fn halve = halved
ELISA
if bash "$STAGE1" -emit pymodule-c -o "$WORK/python.c" "$WORK/python.elisa" >"$WORK/python.log" 2>&1; then
    fail "a Python extension took an f16"
fi
grep -q 'error: -emit pymodule-c supports scalar, .*(target `halved`)' "$WORK/python.log" || { cat "$WORK/python.log" >&2; fail "the Python refusal did not name the function"; }
echo "  Python extension refuses f16"

cat >"$WORK/wasm_export.elisa" <<'ELISA'
def halved(value: f16) -> f16:
    value * 0.5

export fn halve(value: f16) -> f16 = halved
ELISA
if bash "$STAGE1" -emit wasm -o "$WORK/wasm_export.wasm" "$WORK/wasm_export.elisa" >"$WORK/wasm_export.log" 2>&1; then
    fail "a WebAssembly export took an f16"
fi
grep -q "halve: return type 'f16' is not directly representable" "$WORK/wasm_export.log" || { cat "$WORK/wasm_export.log" >&2; fail "the WebAssembly refusal did not name the export"; }
echo "  WebAssembly export refuses f16"

cat >"$WORK/wasm_inner.elisa" <<'ELISA'
def rounded(value: f32) -> f32:
    value.f16().f32()

def rounded_double(value: f64) -> f64:
    value.f16().f64()

def tenths(value: f32) -> f32:
    half_value: f16 = value.f16()
    (half_value * 0.1).f32()

export fn round_to_half(value: f32) -> f32 = rounded
export fn round_double_to_half(value: f64) -> f64 = rounded_double
export fn half_tenths(value: f32) -> f32 = tenths
ELISA
bash "$STAGE1" -emit wasm -o "$WORK/wasm_inner.wasm" "$WORK/wasm_inner.elisa" >"$WORK/wasm_inner.log" 2>&1 || { cat "$WORK/wasm_inner.log" >&2; fail "f16 inside a WebAssembly module did not compile"; }
if ! command -v node >/dev/null 2>&1; then
    echo "  no Node: WebAssembly run skipped"
    echo "half float boundaries smoke OK"
    exit 0
fi
node --input-type=module - "$WORK" <<'JS' || fail "WebAssembly did not round like the native code"
import assert from 'node:assert/strict';
const api = await (await import(`${process.argv[2]}/wasm_inner.mjs`)).default();
const nearest = [[0.1, 0.0999755859375], [70000, Infinity], [-70000, -Infinity], [65519, 65504], [65520, Infinity],
    [2049, 2048], [2051, 2052], [1e-7, 1.1920928955078125e-7], [1e-8, 0], [-0.5, -0.5], [-0, -0]];
for (const [value, expected] of nearest) assert.ok(Object.is(api.round_to_half(value), expected), `${value} rounded to ${api.round_to_half(value)}`);
// Through an f32 this f64 would round to a tie that goes down to 1.
assert.equal(api.round_double_to_half(1.0004882812509095), 1.0009765625);
// Three times the f16 nearest a tenth is a tie between two f16 values and rounds to the even one.
assert.equal(api.half_tenths(3), 0.2998046875);
JS
echo "  WebAssembly rounds f16 like native code"
echo "half float boundaries smoke OK"
