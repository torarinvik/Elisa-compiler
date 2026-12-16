#!/usr/bin/env bash
# Function values on wasm32, where a plain function's value is its index in the function table.
# The mark of a closure must not be a bit that an index can have: plain functions, C functions
# and capturing lambdas are called through values, at odd and even indices, in node.
#
# Usage: test/parity/webassembly_and_gpu/webassembly/wasm32_function_values_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURE="$ROOT/test/fixtures/function_value_tags/table_indices.elisa"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-wasm-values.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

# The second heap lies above 2 GiB, where a closure's address has its highest bit set.
for heap in 0x100000u 0x80010000u; do
  "$ELISA_LLVM_BIN_DIR/clang" --target=wasm32 -O1 -ffreestanding -fno-builtin -nostdlib \
    "-DHEAP_START=$heap" -c -o "$WORK/host-$heap.o" "${FIXTURE%.elisa}.c"
done
for level in O0 O2; do
  if ! "$STAGE1" -emit obj -target-triple wasm32-unknown-unknown "-$level" -o "$WORK/values.o" "$FIXTURE" >"$WORK/out.txt" 2>&1; then
    fail "no object at $level: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
    continue
  fi
  for heap in 0x100000u 0x80010000u; do
    if ! wasm-ld --no-entry --fatal-warnings --export=main --initial-memory=2281701376 --max-memory=4294967296 \
      -o "$WORK/values.wasm" "$WORK/host-$heap.o" "$WORK/values.o" >"$WORK/out.txt" 2>&1; then
      fail "not linked at $level: $(head -1 "$WORK/out.txt")"
      continue
    fi
    result="$(node -e '
      const module = new WebAssembly.Module(require("fs").readFileSync(process.argv[1]));
      try { console.log(new WebAssembly.Instance(module).exports.main()); } catch (error) { console.log(String(error)); }
    ' "$WORK/values.wasm")"
    [[ "$result" == 0 ]] || fail "wrong result at $level with the heap at $heap: $result"
  done
done

[[ "$failures" -eq 0 ]] || exit 1
echo 'wasm32 function values smoke OK: no table index is taken for a closure'
