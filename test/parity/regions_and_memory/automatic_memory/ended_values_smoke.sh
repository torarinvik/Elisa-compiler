#!/usr/bin/env bash
# What a round of work builds ends with the round: each program of
# test/fixtures/memory_of_ended_values needs no more memory for twenty times as many rounds. The
# programs check their values, also while every region that ends is overwritten, so nothing that a
# round keeps may refer to what it gave back.
#
# Usage: test/parity/regions_and_memory/automatic_memory/ended_values_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/memory_of_ended_values"
ROUNDS=500
ALLOWED_GROWTH_KB=2048
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-ended-values.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }

# build PROGRAM ROUNDS OPTIMIZATION: compiles PROGRAM with that many rounds
build() {
  sed "s/^const ROUNDS: usize = .*/const ROUNDS: usize = $2/" "$FIXTURES/$1.elisa" >"$WORK/program.elisa"
  "$ELISA_TOOL_PYTHON" "$ROOT/scripts/run_with_timeout.py" 120 -- "$STAGE1" "$3" -emit exe -o "$WORK/program.exe" "$WORK/program.elisa" >"$WORK/log" 2>&1 \
    || { fail "$1: not built: $(grep -v 'warning:' "$WORK/log" | head -1)"; return 1; }
}

peak_kb() {
  if [[ "$ELISA_HOST_OS" == Darwin ]]; then
    /usr/bin/time -l "$WORK/program.exe" 2>"$WORK/time" >/dev/null || return 1
    awk '/maximum resident/{print int($1 / 1024)}' "$WORK/time"
  else
    /usr/bin/time -v "$WORK/program.exe" 2>"$WORK/time" >/dev/null || return 1
    awk -F: '/Maximum resident/{print int($2)}' "$WORK/time"
  fi
}

for path in "$FIXTURES"/*.elisa; do
  program="$(basename "$path" .elisa)"
  for optimization in 0 2; do
    build "$program" "$ROUNDS" "-O$optimization" || continue
    few="$(peak_kb)" || { fail "$program -O$optimization: wrong values"; continue; }
    build "$program" "$((ROUNDS * 20))" "-O$optimization" || continue
    many="$(peak_kb)" || { fail "$program -O$optimization: wrong values after many rounds"; continue; }
    [[ "$((many - few))" -le "$ALLOWED_GROWTH_KB" ]] || fail "$program -O$optimization: $few KB for $ROUNDS rounds, $many KB for $((ROUNDS * 20))"
  done
  sed 's/^const ROUNDS: usize = .*/const ROUNDS: usize = 3/' "$path" >"$WORK/program.elisa"
  bash "$ROOT/test/parity/region_ledger.sh" "$WORK/counted" "$WORK/program.elisa" >"$WORK/log" 2>&1 \
    || { fail "$program: not built to count its regions: $(grep -v 'warning:' "$WORK/log" | head -1)"; continue; }
  "$WORK/counted" >/dev/null 2>"$WORK/ledger" || fail "$program: a value refers to memory that was given back"
  # A program without regions has no line.
  [[ ! -s "$WORK/ledger" ]] || grep -q ' 0 given back more than once$' "$WORK/ledger" || fail "$program: $(tail -1 "$WORK/ledger")"
done
[[ "$failures" -eq 0 ]] || { echo "ended values smoke: $failures failure(s)" >&2; exit 1; }
echo "ended values smoke OK: memory does not grow with the number of rounds"
