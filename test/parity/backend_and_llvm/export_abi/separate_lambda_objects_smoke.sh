#!/usr/bin/env bash
# Two separately compiled objects that each contain lambdas must link into one program. Both
# number their lambdas from `lambda_0`, so those functions must be local to their object, also
# when the object is emitted in partitions that refer to each other's lambdas.
#
# Usage: test/parity/backend_and_llvm/export_abi/separate_lambda_objects_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/function_value_tags"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
NM="$ELISA_LLVM_BIN_DIR/llvm-nm"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
[[ -f "$RUNTIME" ]] || { echo "separate lambda objects smoke: no runtime object" >&2; exit 2; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-separate-lambdas.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

# Appends functions with enough straight-line work for two partitions (20000 instructions
# each) to a copy of a fixture. Every one of them makes a lambda.
widen() {
  local f k
  cat "$1"
  for f in $(seq 0 59); do
    printf '\ndef making_%s(start: i32) -> fn(i32) -> i32:\n    offset: mutable i32 = start\n' "$f"
    for k in $(seq 1 250); do
      echo "    offset <- (offset * $((k % 13 + 2)) + $((f + k))) % 10007"
    done
    echo '    fn(value: i32) => value + offset'
  done
}

# link_and_run LABEL LEVEL JOBS DIRECTORY
link_and_run() {
  local part status=0
  for part in library program; do
    if ! ELISA_STAGE1_JOBS="$3" "$STAGE1" -emit obj "-$2" -o "$WORK/$part.o" "$4/separate_lambdas_$part.elisa" >"$WORK/out.txt" 2>&1; then
      fail "no $part object, $1 at $2: $(grep -v 'warning:' "$WORK/out.txt" | head -1 || true)"
      return
    fi
  done
  if ! clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/program.o" "$WORK/library.o" "$RUNTIME" >"$WORK/out.txt" 2>&1; then
    fail "not linked, $1 at $2: $(grep -m1 -E 'duplicate|multiple|undefined|error' "$WORK/out.txt" || true)"
    return
  fi
  elisa_run_timeout 10 "$WORK/program" || status=$?
  [[ "$status" -eq 0 ]] || fail "wrong result, $1 at $2 (exit $status)"
}

mkdir "$WORK/wide"
for part in library program; do
  widen "$FIXTURES/separate_lambdas_$part.elisa" >"$WORK/wide/separate_lambdas_$part.elisa"
done
for level in O0 O2; do
  link_and_run "one partition" "$level" 1 "$FIXTURES"
done
# An optimised build drops the unused wide functions before it is partitioned.
link_and_run "two partitions" O0 2 "$WORK/wide"
"$NM" "$WORK/library.o" >"$WORK/symbols.txt"
grep -Eq ' t _?elisa\.part\.n\.lambda_[0-9]+$' "$WORK/symbols.txt" ||
  fail "no lambda is shared between partitions; the partitioned case checks nothing"

[[ "$failures" -eq 0 ]] || exit 1
echo 'separate lambda objects smoke OK: lambdas of separately compiled objects do not collide'
