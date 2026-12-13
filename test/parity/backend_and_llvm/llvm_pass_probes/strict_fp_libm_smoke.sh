#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# -fstrict-fp keeps sin and cos as plain libm calls: no llvm.sin/llvm.cos intrinsics, so
# LLVM cannot fuse a pair into the platform's sincos, which may differ in the last bit. A
# default build keeps the intrinsics.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
SOURCE="$ROOT/test/repro/code_generation/aggregates_and_calls/strict_fp_sin_cos_libm.elisa"
compile() { ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" "$@"; }
fail() { echo "strict fp libm smoke FAIL: $1" >&2; exit 1; }

compile -fstrict-fp -O3 -emit llvm -o "$WORK/strict.ll" "$SOURCE"
! grep -Eq 'llvm\.(sin|cos)\.|sincos' "$WORK/strict.ll" || fail "a strict build still uses sin/cos intrinsics or sincos"
grep -Eq 'call .*@sin\(' "$WORK/strict.ll" || fail "a strict build has no libm sin call"
grep -Eq 'call .*@cos\(' "$WORK/strict.ll" || fail "a strict build has no libm cos call"
compile -O3 -emit llvm -o "$WORK/default.ll" "$SOURCE"
grep -Eq 'llvm\.(sin|cos)\.|sincos' "$WORK/default.ll" || fail "a default build lost the intrinsics"
compile -fstrict-fp -emit exe -o "$WORK/run" "$SOURCE"
"$WORK/run" || fail "the program exited $?"
# The outward-rounding bindings: fma's residual signs, nextafter, log1p and expm1.
compile -fstrict-fp -emit exe -o "$WORK/residuals" "$ROOT/test/repro/code_generation/aggregates_and_calls/exact_residuals_libm.elisa"
"$WORK/residuals" || fail "the exact residual program exited $?"

echo "strict fp libm smoke OK"
