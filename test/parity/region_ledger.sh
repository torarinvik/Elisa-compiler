#!/usr/bin/env bash
# Builds PROGRAM so that it counts its regions (region_ledger.c): every region that ends is
# overwritten, a value that still refers to one reads 0xA5 bytes, and the program ends with a line
# like `regions: 4 made, 0 kept, 0 given back more than once` on its standard error. Valgrind does
# not see regions, since they take their memory straight from the system.
#
# Usage: test/parity/region_ledger.sh OUTPUT PROGRAM.elisa [COMPILER OPTIONS...]
#   ELISA_STAGE1_BIN overrides the compiler; it names the compiled product, not a script that starts it.
. "$(dirname "${BASH_SOURCE[0]}")/../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
[[ $# -ge 2 ]] || { echo "usage: region_ledger.sh OUTPUT PROGRAM.elisa [COMPILER OPTIONS...]" >&2; exit 2; }
if head -c 2 "$STAGE1" | grep -a -q '^#!'; then
  echo "region_ledger.sh: $STAGE1 is a script; set ELISA_STAGE1_BIN to the compiled product" >&2
  exit 2
fi
output="$1" program="$2"
shift 2
"$ELISA_TOOL_PYTHON" "$ROOT/scripts/run_with_timeout.py" 240 -- "$STAGE1" "${@:--O0}" -emit llvm -o "$output.ll" "$program"
# A program that includes the runtime's source defines both itself: its calls are counted all the
# same, and the definitions keep their names.
sed -E '/^define /!s/@(arena_free|arena_reset)\(/@counted_\1(/g' "$output.ll" >"$output.counted.ll"
for function in arena_free arena_reset; do
  grep -qE "^declare .*@counted_$function\(" "$output.counted.ll" || echo "declare void @counted_$function(ptr)" >>"$output.counted.ll"
done
# shellcheck disable=SC2086 # the link flags are a list
"$CLANG" -w $ELISA_LINK_EXE_FLAGS -o "$output" "$output.counted.ll" "$ROOT/test/parity/region_ledger.c" "$RUNTIME" -lm -lpthread
rm -f "$output.ll" "$output.counted.ll"
