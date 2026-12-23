#!/usr/bin/env bash
# Stage0/stage1 regression: a module member's bare RETURN TYPE resolves in its
# own module.
#
# The signature was resolved with no owner set, so a function was declared as
# returning ANOTHER module's same-named struct -- fewer fields, so the call
# stored too few bytes and the tail read back 0.
#
# It MUST check the exit code. The program compiled clean on both stages and
# every field inside the shorter struct was right; only the tail was wrong.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/modules_and_visibility/module_struct_fields/module_struct_return_type.elisa"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Each stage is built the way this project actually builds it: the fixture
# INCLUDES elisacore_runtime.elisa, and stage0 emits that runtime into its own
# object (so a bare `cc` links it, and adding build/runtime/elisacore_runtime.o
# would give 40 duplicate symbols), while stage1 does not (so its object alone
# leaves _arena_free unresolved) and its driver script owns the link.
"$STAGE0" -emit obj -O2 -o "$TMP_DIR/stage0.o" "$FIXTURE" >/dev/null 2>&1
cc "$TMP_DIR/stage0.o" -o "$TMP_DIR/stage0"
"$STAGE1" -emit exe -O2 -o "$TMP_DIR/stage1" "$FIXTURE" >/dev/null 2>&1

# A declined function is the failure mode this guards, and stage1 can still
# write an object while declining -- so check the marker, not just the status.
"$STAGE1" -emit llvm -o "$TMP_DIR/stage1.ll" "$FIXTURE" >/dev/null 2>&1
must_fail rg -q '!elisa\.declined' "$TMP_DIR/stage1.ll"

set +e
"$TMP_DIR/stage0"; stage0_status=$?
"$TMP_DIR/stage1"; stage1_status=$?
set -e
test "$stage0_status" -eq 80
test "$stage1_status" -eq 80

echo "module struct return-type parity OK: stage0 and stage1 return 80"
