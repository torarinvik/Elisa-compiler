#!/usr/bin/env bash
# Stage1 regression: a no-recovery `try` used directly as an argument to another call.
#
# `emit_expression` has no control-flow context, so this used to leave the outer function
# declined instead of propagating the inner error. The backend now materializes the inner
# value through the existing typed propagation path before emitting the outer call.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
SOURCE="$ROOT/test/repro/error_handling/try_expressions/nested_try_direct_argument.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-nested-try-argument.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

[[ -x "$STAGE0" ]] || { echo "nested try argument smoke FAIL: stage0 unavailable" >&2; exit 1; }
[[ -x "$STAGE1" ]] || { echo "nested try argument smoke FAIL: stage1 unavailable" >&2; exit 1; }

"$STAGE0" -emit llvm -O0 -o "$WORK/stage0.ll" "$SOURCE" >/dev/null 2>&1
"$STAGE1" -emit llvm -O0 -o "$WORK/stage1.ll" "$SOURCE" >/dev/null 2>&1

for output in "$WORK/stage0.ll" "$WORK/stage1.ll"; do
    must_fail rg -q '!elisa\.declined' "$output"
    rg -q 'forwarded_text' "$output"
done

"$STAGE1" -emit obj -O2 -o "$WORK/stage1.o" "$SOURCE" >/dev/null 2>&1
[[ -s "$WORK/stage1.o" ]] || failed_here

echo "nested try argument smoke OK: stage0 and stage1 propagate a fallible direct call argument"
