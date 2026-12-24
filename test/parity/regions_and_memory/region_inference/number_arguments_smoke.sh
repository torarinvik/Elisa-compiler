#!/usr/bin/env bash
# A number refers to nothing, whatever it was read from: a call given `values.len.i64()` cannot
# make its other argument keep `values`. A field that a program calls `len` or `count` may hold a
# view, and so may what a function in a field returns: storing those where they outlive their
# region is refused.
#
# Usage: test/parity/regions_and_memory/region_inference/number_arguments_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
export ELISA_DIAGNOSTIC_STYLE="${ELISA_DIAGNOSTIC_STYLE:-plain}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/number_arguments"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-number-arguments.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }
errors() { grep -E '\.elisa:[0-9]+' "$WORK/out.txt" | grep -v 'warning:' || true; }

accepted=0
for program in "$FIXTURES"/accept_*.elisa; do
  name="$(basename "$program" .elisa)"
  accepted=$((accepted + 1))
  for optimization in 0 2; do
    if ! "$STAGE1" -emit exe "-O$optimization" -o "$WORK/$name" "$program" >"$WORK/out.txt" 2>&1; then
      fail "$name -O$optimization: not built: $(errors | head -1)"
    elif ! elisa_run_timeout 10 "$WORK/$name"; then
      fail "$name -O$optimization: the built program failed"
    fi
  done
done

# Every error is about the view that would outlive its region.
refused=0
for program in "$FIXTURES"/reject_*.elisa; do
  name="$(basename "$program" .elisa)"
  refused=$((refused + 1))
  if "$STAGE1" -emit obj -O0 -o "$WORK/$name.o" "$program" >"$WORK/out.txt" 2>&1; then
    fail "$name: accepted"
  elif ! errors | grep -q . || errors | grep -Fvq 'value escapes its inferred region via store into longer-lived storage'; then
    fail "$name: refused for another reason: $(errors | head -2)"
  fi
done

[[ "$accepted" -gt 0 && "$refused" -gt 0 ]] || fail "no programs in $FIXTURES"
[[ "$failures" -eq 0 ]] || { echo "number arguments smoke: $failures failure(s)" >&2; exit 1; }
echo "number arguments smoke OK: $accepted programs run, $refused refused"
