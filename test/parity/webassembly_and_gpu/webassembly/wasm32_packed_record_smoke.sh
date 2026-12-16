#!/usr/bin/env bash
# Packed enums in the array-of-structs store on wasm32. The runtime takes a record's index as a
# usize, 32 bits there, and WebAssembly checks the signature of every call: a program that
# passes the index with another width does not link. The program reads records in every way the
# language has, is linked without warnings and runs in node, where it exits 0.
#
# Usage: test/parity/webassembly_and_gpu/webassembly/wasm32_packed_record_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURE="$ROOT/test/parity/fixtures/packed_stores/packed_aos_record_reads.elisa"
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

for level in O0 O2; do
  if ! "$STAGE1" -emit obj -target-triple wasm32-unknown-unknown "-$level" -o "$WORK/program.o" "$FIXTURE" >"$WORK/out.txt" 2>&1; then
    fail "no object at $level: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
    continue
  fi
  if ! wasm-ld --no-entry --fatal-warnings --gc-sections --export=main \
    -o "$WORK/program.wasm" "$WORK/host.o" "$WORK/program.o" "$WORK/runtime.o" >"$WORK/out.txt" 2>&1; then
    fail "not linked at $level: $(head -1 "$WORK/out.txt")"
    continue
  fi
  result="$(node -e '
    const module = new WebAssembly.Module(require("fs").readFileSync(process.argv[1]));
    try { console.log(String(new WebAssembly.Instance(module).exports.main())); } catch (error) { console.log(String(error)); }
  ' "$WORK/program.wasm")"
  [[ "$result" == 0 ]] || fail "wrong result at $level: $result"
done

[[ "$failures" -eq 0 ]] || exit 1
echo 'wasm32 packed record smoke OK: every way to read a record links and runs in node at -O0 and -O2'
