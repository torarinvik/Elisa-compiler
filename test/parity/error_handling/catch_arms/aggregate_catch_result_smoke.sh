#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
REPO_ROOT="$ROOT"
export ELISA_CORE REPO_ROOT
source "$ROOT/test/parity/shared/resolve_elisac.sh"
STAGE0="$ELISACORE_BIN"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
SOURCE="$ROOT/test/repro/error_handling/catch_subsets_and_payloads/catch_aggregate_result.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-aggregate-catch.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

[[ -x "$STAGE0" ]] || { echo "aggregate catch result smoke FAIL: stage0 unavailable" >&2; exit 1; }
[[ -x "$STAGE1" ]] || { echo "aggregate catch result smoke FAIL: stage1 unavailable" >&2; exit 1; }

compile_and_run() {
    local name="$1"
    local compiler="$2"
    local object="$WORK/$name.o"
    local executable="$WORK/$name"
    local llvm="$WORK/$name.ll"

    "$compiler" -emit llvm -O0 -o "$llvm" "$SOURCE" >/dev/null 2>&1
    must_fail rg -q '!elisa\.declined' "$llvm"
    rg -q 'define .*@consume\(' "$llvm"
    rg -q 'alloca %Box' "$llvm"
    rg -q 'phi i64|alloca i64' "$llvm"

    "$compiler" -emit obj -O2 -o "$object" "$SOURCE" >/dev/null 2>&1
    clang -o "$executable" "$object"
    set +e
    "$executable"
    local result=$?
    set -e
    [[ "$result" -eq 49 ]] || failed_here
}

compile_and_run stage0 "$STAGE0"
compile_and_run stage1 "$STAGE1"

echo "aggregate catch result smoke OK: aggregate error payloads can be caught into scalar arm results in both compiler generations"
