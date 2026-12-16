#!/usr/bin/env bash
# Packed enums in every store on wasm32. The runtime takes indexes and word offsets as a usize
# and hands rows out in words, all 32 bits there. WebAssembly checks the signature of every call,
# so an argument of another width does not link, and a payload wider than one word has to be read
# as several. Each program reads rows in every way the language has, is linked without warnings
# and runs in node.
#
# Usage: test/parity/webassembly_and_gpu/webassembly/wasm32_packed_record_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/parity/fixtures/packed_stores"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-wasm-packed.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

"$ELISA_LLVM_BIN_DIR/clang" --target=wasm32 -O1 -ffreestanding -fno-builtin -nostdlib \
  -c -o "$WORK/host.o" "$ROOT/test/fixtures/effects/resumable/wasm32_host.c"
ELISA_STAGE1_RUNTIME_STD=1 "$STAGE1" -emit obj -target-triple wasm32-unknown-unknown -O0 -o "$WORK/runtime.o" \
  "$ROOT/elisacore_std/native_runtime_support.elisa" >"$WORK/out.txt" 2>&1 ||
  { echo "FAIL no runtime object: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)" >&2; exit 1; }

# check NAME SOURCE EXPECTED
check() {
  local name="$1" source="$2" expected="$3" level result
  for level in O0 O2; do
    if ! "$STAGE1" -emit obj -target-triple wasm32-unknown-unknown "-$level" -o "$WORK/program.o" "$source" >"$WORK/out.txt" 2>&1; then
      fail "$name: no object at $level: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
      continue
    fi
    if ! wasm-ld --no-entry --fatal-warnings --gc-sections --export=main \
      -o "$WORK/program.wasm" "$WORK/host.o" "$WORK/program.o" "$WORK/runtime.o" >"$WORK/out.txt" 2>&1; then
      fail "$name: not linked at $level: $(head -1 "$WORK/out.txt")"
      continue
    fi
    result="$(node -e '
      const module = new WebAssembly.Module(require("fs").readFileSync(process.argv[1]));
      try { console.log(String(new WebAssembly.Instance(module).exports.main())); } catch (error) { console.log(String(error)); }
    ' "$WORK/program.wasm")"
    [[ "$result" == "$expected" ]] || fail "$name: wrong result at $level: $result, expected $expected"
  done
}

check aos_record_reads "$FIXTURES/packed_aos_record_reads.elisa" 0
check mixed_profiles "$FIXTURES/packed_mixed_profiles.elisa" 42
check three_modes "$FIXTURES/packed_mixed_profile_three_modes.elisa" 84
check side_common "$FIXTURES/packed_mixed_profile_side_common.elisa" 47
check inline_common "$FIXTURES/packed_mixed_profile_inline_common.elisa" 47
for profile in canonical retained_reads build_heavy; do
  for case_name in word_store_reads:0 deep_nested_patterns:42; do
    source="$WORK/${case_name%:*}.elisa"
    sed "s/@packed_profile(build_heavy)/@packed_profile($profile)/" "$FIXTURES/packed_${case_name%:*}.elisa" >"$source"
    check "${case_name%:*} $profile" "$source" "${case_name#*:}"
  done
done

[[ "$failures" -eq 0 ]] || exit 1
echo 'wasm32 packed record smoke OK: rows of every store read right in node at -O0 and -O2'
