#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# The program includes the runtime's source, so only the optional hooks are missing.
source "$ROOT/test/parity/shared/native_optional_hook_objects.sh"
elisa_native_optional_hook_objects "$WORK" "$ROOT"
for compiler in "$STAGE0" "$STAGE1"; do
    "$compiler" -emit obj -O2 -o "$WORK/test.o" "$ROOT/test/parity/lexer_and_parser/lexer/lexer_buffer_return.elisa" > "$WORK/compile.log" 2>&1 || { cat "$WORK/compile.log"; exit 1; }
    clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/test" "$WORK/test.o" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}"
    "$WORK/test"
done
printf 'lexer returned-buffer lifetime: stage0/stage1 runtime PASS\n'
