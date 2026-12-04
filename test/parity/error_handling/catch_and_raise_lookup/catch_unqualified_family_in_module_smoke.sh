#!/usr/bin/env bash
# A catch arm inside the module that declares the error set may name its variants
# unqualified, as `raise` does there. The fixture checks every result itself and exits
# with the number of the first check that failed. Without its last arm the exhaustive
# catch must report only the variant it no longer handles.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/error_handling/catch_qualified_families/catch_unqualified_family_in_module.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-catch-unqualified-family.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
for level in -O0 -O2; do
    "$STAGE1" -emit exe "$level" -o "$WORK/probe" "$SOURCE" >/dev/null
    "$WORK/probe" || { echo "catch_unqualified_family_in_module_smoke FAIL at $level: check $? did not hold" >&2; exit 1; }
done
fail() { echo "catch_unqualified_family_in_module_smoke FAIL: $1" >&2; exit 1; }
grep -v 'Fault.WrongVersion(expected, found)' "$SOURCE" > "$WORK/missing.elisa"
if "$STAGE1" -emit llvm -o "$WORK/missing.ll" "$WORK/missing.elisa" >"$WORK/missing.out" 2>&1; then
    fail "the catch without its WrongVersion arm was accepted"
fi
grep -q 'non-exhaustive catch over Fault; missing Fault.WrongVersion' "$WORK/missing.out" \
    || fail "the missing variant was not reported: $(cat "$WORK/missing.out")"
! grep -q 'does not match' "$WORK/missing.out" || fail "an unqualified arm was refused: $(cat "$WORK/missing.out")"
echo 'catch unqualified family in module smoke OK'
