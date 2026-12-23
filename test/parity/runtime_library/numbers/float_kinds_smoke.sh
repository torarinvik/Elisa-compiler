#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# std:elisacore_float_kinds.elisa: the infinities as constants, `is_finite` and `is_nan`, for f64 and
# f32. The answers are the same where fast arithmetic may assume that there is no NaN, and a
# WebAssembly object needs nothing from outside for them.
#
# Usage: test/parity/runtime_library/numbers/float_kinds_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
work="$(mktemp -d "${TMPDIR:-/tmp}/float-kinds.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "float kinds smoke FAIL: $*" >&2; exit 1; }

cat > "$work/kinds.elisa" <<'EOF'
include "std:elisacore_float_kinds.elisa"

# A number of each kind, made at run time so that nothing is known when this is compiled.
def of(kind: i64) -> f64:
    zero: f64 = (kind - kind).f64()
    match kind:
        0: 1.5
        1: zero
        2: 1.0 / zero
        3: -1.0 / zero
        4: zero / zero
        5: 1.7976931348623157e308
        _: 5e-324
def of_single(kind: i64) -> f32:
    zero: f32 = (kind - kind).f32()
    match kind:
        0: 1.5
        1: zero
        2: 1.0 / zero
        3: -1.0 / zero
        4: zero / zero
        5: 3.4028234663852886e38
        _: 1e-45
struct Range:
    low: f64 = Floats::INFINITY
    high: f64 = Floats::NEGATIVE_INFINITY
def main() -> i32:
    for kind in 0..<7:
        finite: bool = kind < 2 or kind > 4
        return 1 if Floats::is_finite(of(kind)) != finite
        return 2 if Floats::is_finite(of_single(kind)) != finite
        return 3 if Floats::is_nan(of(kind)) != (kind == 4)
        return 4 if Floats::is_nan(of_single(kind)) != (kind == 4)
    range = Range{}
    return 5 if Floats::is_finite(range.low) or Floats::is_finite(range.high) or Floats::is_nan(range.low)
    return 6 if Floats::is_finite(Floats::INFINITY_F32) or Floats::is_nan(Floats::NEGATIVE_INFINITY_F32)
    return 7 if of(5) >= Floats::INFINITY or of(5) <= Floats::NEGATIVE_INFINITY
    return 8 if of_single(5) >= Floats::INFINITY_F32 or of_single(5) <= Floats::NEGATIVE_INFINITY_F32
    0
EOF
for flags in "-O0" "-O2" "-O3 -ffast-math" "-O3 -fstrict-fp"; do
  # shellcheck disable=SC2086
  "$ELISAC" $flags -emit obj -o "$work/kinds.o" "$work/kinds.elisa" > "$work/out.txt" 2>&1 || fail "$flags: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
  cc $ELISA_LINK_EXE_FLAGS "$work/kinds.o" "$RUNTIME" -o "$work/kinds"
  "$work/kinds" || fail "$flags: exited $?"
done

# The functions alone, as a page would use them.
sed -n '1p' "$work/kinds.elisa" > "$work/page.elisa"
cat >> "$work/page.elisa" <<'EOF'
def usable(loss: f64) -> bool:
    Floats::is_finite(loss) and loss < Floats::INFINITY
export fn usable(loss: f64) -> bool = usable
EOF
"$ELISAC" -O2 -target-triple wasm32-unknown-unknown -emit obj -o "$work/page.wasm" "$work/page.elisa" > "$work/out.txt" 2>&1 || fail "WebAssembly: $(grep -v 'warning:' "$work/out.txt" | head -1 || true)"
! LC_ALL=C grep -aqE 'isfinite|isnan|__is' "$work/page.wasm" || fail "the WebAssembly object calls a library function"
echo "float kinds smoke OK"
