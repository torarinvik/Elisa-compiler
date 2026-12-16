#!/usr/bin/env bash
# Integer literals on wasm32, where `int`, `isize` and `usize` have 32 bits: a literal that its
# place cannot hold is refused with its position and value, never cut to its low 32 bits, and a
# literal that fits still gives the right answer in node. A 64-bit target accepts both programs.
#
# Usage: test/parity/webassembly_and_gpu/webassembly/wasm32_literal_width_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/wasm/literal_width"
WASM=(-target-triple wasm32-unknown-unknown)
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-wasm-literals.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fail() { echo "FAIL $1" >&2; exit 1; }

# Each refused literal as LINE VALUE: what the fixture says, then what the compiler says.
awk '/# cut -?[0-9]+$/ { print NR, $NF }' "$FIXTURES/refused.elisa" | sort -u >"$WORK/expected.txt"
[[ -s "$WORK/expected.txt" ]] || fail "refused.elisa marks no literal"
status=0
"$STAGE1" -emit obj "${WASM[@]}" -O0 -o "$WORK/refused.o" "$FIXTURES/refused.elisa" >"$WORK/out.txt" 2>&1 || status=$?
[[ "$status" -eq 1 ]] || fail "refused.elisa: exit status $status instead of 1"
[[ ! -e "$WORK/refused.o" ]] || fail "refused.elisa: an object was written"
sed -nE 's/^.*refused\.elisa:([0-9]+):.* integer (literal|value) (-?[0-9]+) does not fit in .*$/\1 \3/p' "$WORK/out.txt" |
  sort -u >"$WORK/actual.txt"
diff "$WORK/expected.txt" "$WORK/actual.txt" >&2 || fail "refused.elisa: the literals refused differ from those marked"
"$STAGE1" -emit obj -O0 -o "$WORK/refused.o" "$FIXTURES/refused.elisa" >"$WORK/out.txt" 2>&1 ||
  fail "refused.elisa: refused on this 64-bit host: $(head -1 "$WORK/out.txt")"

"$ELISA_LLVM_BIN_DIR/clang" --target=wasm32 -O1 -ffreestanding -fno-builtin -nostdlib \
  -c -o "$WORK/host.o" "$ROOT/test/fixtures/effects/resumable/wasm32_host.c"
ELISA_STAGE1_RUNTIME_STD=1 "$STAGE1" -emit obj "${WASM[@]}" -O0 -o "$WORK/runtime.o" \
  "$ROOT/elisacore_std/native_runtime_support.elisa" >"$WORK/out.txt" 2>&1 || fail "no runtime object: $(head -1 "$WORK/out.txt")"
for level in O0 O2; do
  "$STAGE1" -emit obj "${WASM[@]}" "-$level" -o "$WORK/accepted.o" "$FIXTURES/accepted.elisa" >"$WORK/out.txt" 2>&1 ||
    fail "accepted.elisa: no object at $level: $(head -1 "$WORK/out.txt")"
  wasm-ld --no-entry --fatal-warnings --gc-sections --export=main -o "$WORK/accepted.wasm" \
    "$WORK/host.o" "$WORK/accepted.o" "$WORK/runtime.o" >"$WORK/out.txt" 2>&1 || fail "accepted.elisa: not linked at $level: $(head -1 "$WORK/out.txt")"
  result="$(node -e '
    const module = new WebAssembly.Module(require("fs").readFileSync(process.argv[1]));
    console.log(new WebAssembly.Instance(module).exports.main());
  ' "$WORK/accepted.wasm")"
  [[ "$result" == 0 ]] || fail "accepted.elisa: wrong result at $level: $result"
done
echo "wasm32 literal width smoke OK: $(wc -l <"$WORK/expected.txt" | tr -d ' ') literals refused, the rest right in node at -O0 and -O2"
