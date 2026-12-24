#!/usr/bin/env bash
# A call ends a region only if a function that it runs can. `sort` runs the comparison it is given,
# so a plain comparison leaves the caller's region alone, and a closure that empties the region
# does not. A call runs the function its name stands for where it is written: a local that has
# ended hides nothing, one that is still there does, and a function that takes another number of
# arguments is not called.
#
# Usage: test/parity/regions_and_memory/region_inference/given_functions_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
export ELISA_DIAGNOSTIC_STYLE="${ELISA_DIAGNOSTIC_STYLE:-plain}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/given_functions"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-given-functions.XXXXXX")"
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

# The only error is the read of a value whose region may have ended.
refused=0
for program in "$FIXTURES"/reject_*.elisa; do
  name="$(basename "$program" .elisa)"
  refused=$((refused + 1))
  if "$STAGE1" -emit obj -O0 -o "$WORK/$name.o" "$program" >"$WORK/out.txt" 2>&1; then
    fail "$name: accepted"
  elif [[ "$(errors | wc -l | tr -d ' ')" != 1 ]] || ! errors | grep -Fq 'value "values" cannot be used: region dependency facts were invalidated by destroy of region "owner"'; then
    fail "$name: refused for another reason: $(errors | head -2)"
  fi
done

[[ "$accepted" -gt 0 && "$refused" -gt 0 ]] || fail "no programs in $FIXTURES"
[[ "$failures" -eq 0 ]] || { echo "given functions smoke: $failures failure(s)" >&2; exit 1; }
echo "given functions smoke OK: $accepted programs run, $refused refused"
