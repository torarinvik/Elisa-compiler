#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Stage0/stage1 soundness regression: enum identity includes its declaring module.
# Two same-named enums have different declaration ordinals; selecting the first
# bare-name row would compile but make the Beta check return the wrong answer.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
FIXTURE="$ROOT/test/repro/modules_and_visibility/module_namespacing/module_enum_namespacing.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-enum-namespacing.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

[[ -x "$STAGE0" ]] || { echo "module enum namespacing smoke FAIL: stage0 unavailable" >&2; exit 1; }
[[ -x "$STAGE1" ]] || { echo "module enum namespacing smoke FAIL: stage1 unavailable" >&2; exit 1; }

"$STAGE0" -emit obj -O0 -o "$WORK/stage0.o" "$FIXTURE" >/dev/null 2>&1
# Stage0's embedded runtime exposes optional native-callback and profiler hooks. The
# ordinary runtime link supplies them in production; provide the same no-op ABI here so
# this regression tests enum semantics rather than an unrelated host-link choice.
cc $ELISA_LINK_EXE_FLAGS -fno-builtin "$WORK/stage0.o" "$ROOT/scripts/pymodule_runtime_fallback.c" "$ROOT/test/parity/profile_hooks.c" -o "$WORK/stage0"
"$STAGE1" -emit exe -O0 -o "$WORK/stage1" "$FIXTURE" >/dev/null 2>&1
"$STAGE1" -emit llvm -O0 -o "$WORK/stage1.ll" "$FIXTURE" >/dev/null 2>&1
must_fail rg -q '!elisa\.declined' "$WORK/stage1.ll"

set +e
"$WORK/stage0"
stage0_status=$?
"$WORK/stage1"
stage1_status=$?
set -e
test "$stage0_status" -eq 0
test "$stage1_status" -eq 0

echo "module enum namespacing soundness OK: both stages preserve module-local ordinals"
