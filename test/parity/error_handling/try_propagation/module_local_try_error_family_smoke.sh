#!/usr/bin/env bash
# Stage0/stage1 parity: same-named module-local fallible calls must retain the
# caller's lexical error family during `try` propagation.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
FIXTURE="$ROOT/test/repro/error_handling/error_calls_and_families/module_local_try_error_family.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-module-local-try.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

[[ -x "$STAGE0" ]] || { echo "module-local try error-family smoke FAIL: stage0 unavailable" >&2; exit 1; }
[[ -x "$STAGE1" ]] || { echo "module-local try error-family smoke FAIL: stage1 unavailable" >&2; exit 1; }

"$STAGE0" -emit llvm -O0 -o "$WORK/stage0.ll" "$FIXTURE" >/dev/null 2>&1
"$STAGE1" -emit llvm -O0 -o "$WORK/stage1.ll" "$FIXTURE" >/dev/null 2>&1

for output in "$WORK/stage0.ll" "$WORK/stage1.ll"; do
    [[ -s "$output" ]] || failed_here
    must_fail rg -q '!elisa\.declined' "$output"
    rg -q 'First.*step' "$output"
    rg -q 'Second.*step' "$output"
done

echo "module-local try error-family parity OK: same-named module calls preserve lexical error sets"
