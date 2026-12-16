#!/usr/bin/env bash
# Resumable effect handlers on wasm32: the programs of resumable_effect_smoke.sh, linked
# without warnings and run in node. WebAssembly checks the signature of every call, so a C
# allocator that is declared with a 64-bit size does not link, and a suspended call through
# a wrong function value stops the program. Each program exits 0 when its answer is right.
#
# Usage: test/parity/webassembly_and_gpu/webassembly/wasm32_resumable_effects_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/effects/resumable"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-wasm-resumable.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

"$ELISA_LLVM_BIN_DIR/clang" --target=wasm32 -O1 -ffreestanding -fno-builtin -nostdlib \
  -c -o "$WORK/host.o" "$FIXTURES/wasm32_host.c"
ELISA_STAGE1_RUNTIME_STD=1 "$STAGE1" -emit obj -target-triple wasm32-unknown-unknown -O0 -o "$WORK/runtime.o" \
  "$ROOT/elisacore_std/native_runtime_support.elisa" >"$WORK/out.txt" 2>&1 ||
  { echo "FAIL no runtime object: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)" >&2; exit 1; }

programs=0
for fixture in "$FIXTURES"/resumable_*.elisa; do
  program="$(basename "$fixture" .elisa)"
  case "$program" in
    *.neg) continue ;;
    # These two need more than resumable effects. Reading a packed enum passes the runtime's
    # ctx_aos_store_record a 64-bit index, which does not link on wasm32.
    resumable_packed_store | resumable_read_in_place) continue ;;
    # Its loop bound, the largest i64, does not fit the 32-bit counter of a wasm32 loop.
    resumable_generator_early_stop) continue ;;
  esac
  programs=$((programs + 1))
  for level in O0 O2; do
    if ! "$STAGE1" -emit obj -target-triple wasm32-unknown-unknown "-$level" -o "$WORK/program.o" "$fixture" >"$WORK/out.txt" 2>&1; then
      fail "$program: no object at $level: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
      continue
    fi
    if ! wasm-ld --no-entry --fatal-warnings --gc-sections --export=main \
      -o "$WORK/program.wasm" "$WORK/host.o" "$WORK/program.o" "$WORK/runtime.o" >"$WORK/out.txt" 2>&1; then
      fail "$program: not linked at $level: $(head -1 "$WORK/out.txt")"
      continue
    fi
    result="$(node -e '
      const module = new WebAssembly.Module(require("fs").readFileSync(process.argv[1]));
      try { console.log(String(new WebAssembly.Instance(module).exports.main())); } catch (error) { console.log(String(error)); }
    ' "$WORK/program.wasm")"
    [[ "$result" == 0 ]] || fail "$program: wrong result at $level: $result"
  done
done

[[ "$programs" -gt 0 ]] || fail "no programs in $FIXTURES"
[[ "$failures" -eq 0 ]] || { echo "wasm32 resumable effects smoke: $failures failure(s)" >&2; exit 1; }
echo "wasm32 resumable effects smoke OK: $programs programs suspend, resume and cancel in node at -O0 and -O2"
