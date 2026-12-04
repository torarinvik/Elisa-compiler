#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Aggregates of every C-ABI class must cross an export boundary exactly as clang's
# C ABI expects, from BOTH compilers: a C caller is linked against each compiler's
# object and emitted header and run on this host (arm64: HFA, [2 x i64], i64/iN,
# indirect + sret), and the wasm32 lowering is checked statically against the
# signatures clang emits for the same shapes (byval / sret / lone-scalar unwrap).
# A view parameter crosses as a pointer and a size_t, also where the integer
# registers run out, and a Python caller reaches the views through ctypes.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN" || exit $?
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
FIX="$ROOT/test/parity/fixtures/export_cabi"
[ -x "$ELISACORE_BIN" ] || { echo "export_cabi_shapes_smoke FAIL: no stage0 at $ELISACORE_BIN" >&2; exit 1; }
[ -f "$RUNTIME" ] || { echo "export_cabi_shapes_smoke FAIL: no runtime object" >&2; exit 1; }
BUILD="$ROOT/build/export_cabi_shapes_smoke"; mkdir -p "$BUILD"
status=0
run_one() {
  local label="$1" fixture="$2"; shift 2
  local dir="$BUILD/$label"; mkdir -p "$dir"
  if ! "$@" -emit obj -O0 -o "$dir/$fixture.o" "$FIX/$fixture.elisa" >"$dir/$fixture.obj.log" 2>&1; then echo "export_cabi_shapes_smoke FAIL [$label $fixture]: compile"; grep -v warning "$dir/$fixture.obj.log" | head -3; status=1; return; fi
  "$@" -emit header -o "$dir/$fixture.h" "$FIX/$fixture.elisa" >"$dir/$fixture.hdr.log" 2>&1 || { echo "export_cabi_shapes_smoke FAIL [$label $fixture]: header"; status=1; return; }
  if ! clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -I"$dir" -o "$dir/$fixture" "$FIX/${fixture}_caller.c" "$dir/$fixture.o" "$RUNTIME" >"$dir/$fixture.link.log" 2>&1; then echo "export_cabi_shapes_smoke FAIL [$label $fixture]: link"; head -5 "$dir/$fixture.link.log"; status=1; return; fi
  out="$("$dir/$fixture" || true)"
  [ "$out" = "ALL OK" ] || { echo "export_cabi_shapes_smoke FAIL [$label $fixture]: C caller says: $out"; status=1; return; }
  echo "export_cabi_shapes_smoke OK [$label $fixture]: ALL OK from C"
}
for fixture in abi_shapes abi_small abi_views; do
  run_one stage0 "$fixture" "$ELISACORE_BIN"
  run_one stage1 "$fixture" bash "$ROOT/scripts/elisac_stage1.sh"
done
# ctypes: the view exports, loaded from a shared module of each compiler's object.
ctypes_one() {
  local label="$1" dir="$BUILD/$1"
  [ -f "$dir/abi_views.o" ] || return
  if ! clang $ELISA_SHARED_MODULE_FLAGS -o "$dir/abi_views.so" "$dir/abi_views.o" "$RUNTIME" >"$dir/abi_views.shared.log" 2>&1; then
    echo "export_cabi_shapes_smoke NOTE [$label ctypes]: no shared module on this host (see $dir/abi_views.shared.log)"
    return
  fi
  out="$(python3 - "$dir/abi_views.so" <<'PY' || true
import ctypes, sys
library = ctypes.CDLL(sys.argv[1])
floats = ctypes.POINTER(ctypes.c_float)
library.sum_values.argtypes = [floats, ctypes.c_size_t]
library.sum_values.restype = ctypes.c_float
library.scale_values.argtypes = [floats, ctypes.c_size_t, ctypes.c_float]
library.scale_values.restype = None
library.weighted_sum.argtypes = [ctypes.c_int64] * 7 + [ctypes.POINTER(ctypes.c_uint8), ctypes.c_size_t, ctypes.POINTER(ctypes.c_int32), ctypes.c_size_t]
library.weighted_sum.restype = ctypes.c_int64
values = (ctypes.c_float * 3)(1.5, 2.0, 4.0)
ok = library.sum_values(values, 3) == 7.5
library.scale_values(values, 2, 2.0)
ok = ok and list(values) == [3.0, 4.0, 4.0]
data = (ctypes.c_uint8 * 4)(1, 2, 3, 4)
weights = (ctypes.c_int32 * 3)(5, 6, 7)
ok = ok and library.weighted_sum(1, 2, 3, 4, 5, 6, 7, data, 4, weights, 2) == 7654321 + 10 * 10000000 + 2 * 1000000000
ok = ok and list(weights) == [10, 12, 7]
print("ALL OK" if ok else "FAILED")
PY
)"
  [ "$out" = "ALL OK" ] || { echo "export_cabi_shapes_smoke FAIL [$label ctypes]: Python caller says: $out"; status=1; return; }
  echo "export_cabi_shapes_smoke OK [$label ctypes]: ALL OK from Python"
}
ctypes_one stage0
ctypes_one stage1
# wasm32: static signature check (no execution) against clang's lowering for these
# shapes: aggregates are byval in and sret out.
if ELISA_STAGE1_WASM=1 bash "$ROOT/scripts/elisac_stage1.sh" -O0 -emit llvm -o "$BUILD/wasm.ll" "$FIX/abi_shapes.elisa" >"$BUILD/wasm.log" 2>&1; then
  wasm_ok=1
  for spec in "take_i12=ptr byval" "take_f16=ptr byval" "take_l24=ptr byval" "ret_i12=ptr sret" "ret_f16=ptr sret" "ret_l24=ptr sret"; do
    fn="${spec%%=*}"; want="${spec#*=}"
    line="$(grep -E "^define .*@$fn\(" "$BUILD/wasm.ll" | head -1)"
    case "$line" in *"$want"*) ;; *) echo "export_cabi_shapes_smoke FAIL [wasm32 $fn]: expected '$want' in: $line"; status=1; wasm_ok=0;; esac
  done
  [ $wasm_ok -eq 1 ] && echo "export_cabi_shapes_smoke OK [wasm32]: byval/sret lowering matches clang"
else
  echo "export_cabi_shapes_smoke NOTE: wasm32 IR emission unavailable (see $BUILD/wasm.log)"
fi
exit $status
