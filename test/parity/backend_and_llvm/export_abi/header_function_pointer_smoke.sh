#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
FIXTURE="$ROOT/test/repro/foreign_interfaces/exports_headers_and_linking/header_function_pointer.elisa"

[[ -x "$STAGE0" ]] || { echo "header_function_pointer_smoke FAIL: no stage0 at $STAGE0" >&2; exit 1; }
[[ -x "$STAGE1" ]] || { echo "header_function_pointer_smoke FAIL: no stage1 at $STAGE1" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

"$STAGE0" -emit header -o "$WORK/stage0.h" "$FIXTURE"
ELISA_STAGE1_BIN="$STAGE1" "$ROOT/scripts/elisac_stage1.sh" \
  -emit header -o "$WORK/stage1.h" "$FIXTURE"
cmp "$WORK/stage0.h" "$WORK/stage1.h"
grep -q 'void (\*callback)(void \*arg0, int32_t arg1);' "$WORK/stage1.h"
cc -x c -fsyntax-only "$WORK/stage1.h"
c++ -x c++ -fsyntax-only "$WORK/stage1.h"

# Exported functions that take callbacks: a C program compiled against the generated header,
# where a wrong callback type is an error, calls each of them.
CALLBACKS="$ROOT/test/repro/foreign_interfaces/exports_headers_and_linking/exported_callback_parameters.elisa"
ELISA_STAGE1_BIN="$STAGE1" "$ROOT/scripts/elisac_stage1.sh" -emit header -o "$WORK/callbacks.h" "$CALLBACKS"
ELISA_STAGE1_BIN="$STAGE1" "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$WORK/callbacks.o" "$CALLBACKS"
cc $ELISA_LINK_EXE_FLAGS -Wall -Werror -I "$WORK" -o "$WORK/caller" "${CALLBACKS%/*}/exported_callback_caller.c" "$WORK/callbacks.o" "$ROOT/build/runtime/elisacore_runtime.o"
elisa_run_timeout 10 "$WORK/caller" || { echo "header_function_pointer_smoke FAIL: $? wrong answers from exported callbacks" >&2; exit 1; }
c++ -x c++ -fsyntax-only "$WORK/callbacks.h"
echo "header_function_pointer_smoke OK: stage0/stage1 C ABI headers agree, and C calls the exported callbacks"
