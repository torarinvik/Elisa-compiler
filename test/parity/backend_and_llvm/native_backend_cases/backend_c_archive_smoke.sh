#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
AR_BIN="${AR:-$(command -v ar || true)}"
if [[ -z "$AR_BIN" ]]; then
    echo "backend_c_archive_smoke SKIP: ar not found"
    exit 0
fi
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
runtime="$ROOT/build/runtime/elisacore_runtime.o"
if [[ ! -f "$runtime" ]]; then
    echo "backend_c_archive_smoke FAIL: the seed's runtime object is not present: $runtime" >&2
    exit 1
fi
mkdir -p "$ROOT/build/c_archive_smoke"
# The user object: three nested generic instantiations, compiled here by Stage1 so the
# smoke does not depend on what other checks left in build/.
source="$ROOT/build/c_archive_smoke/case_generic_nested_3.elisa"
object="$ROOT/build/c_archive_smoke/case_generic_nested_3.o"
printf '%b' 'def a3[T](x: T) -> T:\n    return a2(x)\n\ndef a2[T](x: T) -> T:\n    return a1(x)\n\ndef a1[T](x: T) -> T:\n    return x\n\ndef main() -> i64:\n    n: i64 = 42\n    return a3(n)\n' >"$source"
rm -f "$object"
"$STAGE1" -emit obj -O0 -o "$object" "$source" >"$object.log" 2>&1 || {
    echo "backend_c_archive_smoke FAIL: Stage1 could not compile the user object" >&2
    cat "$object.log" >&2
    exit 1
}
[[ -s "$object" ]] || { echo "backend_c_archive_smoke FAIL: Stage1 wrote no user object" >&2; exit 1; }
archive="$ROOT/build/c_archive_smoke/libelisa.a"
AR="$AR_BIN" python3 "$ROOT/scripts/interop_packaging/emit_c_archive.py" --output "$archive" "$object" "$runtime"
[[ -s "$archive" ]] || { echo "backend_c_archive_smoke FAILED: archive is empty"; exit 1; }
members="$($AR_BIN -t "$archive")"
grep -q 'case_generic_nested_3.o' <<<"$members" || { echo "backend_c_archive_smoke FAILED: user object missing"; exit 1; }
grep -q 'elisacore_runtime.o' <<<"$members" || { echo "backend_c_archive_smoke FAILED: runtime object missing"; exit 1; }
echo "backend_c_archive_smoke OK"
