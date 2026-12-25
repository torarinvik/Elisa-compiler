#!/usr/bin/env bash
# A local that gets an owner of a region without a written type, `kept = made()`, hands it on only
# by `move kept`, as one with a written type does. A copy would give the region back twice.
#
# Usage: test/parity/regions_and_memory/owned_regions/unwritten_owner_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
export ELISA_DIAGNOSTIC_STYLE="${ELISA_DIAGNOSTIC_STYLE:-plain}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/unwritten_owners"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-unwritten-owners.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }
errors() { grep -E '\.elisa:[0-9]+' "$WORK/out.txt" | grep -v 'warning:' || true; }

accepted=0
for program in "$FIXTURES"/accepted/*.elisa; do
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

# What the error for a program says to write. Before the dot of a method only the owner may move.
advice() {
  case "$1" in
    method | method_with_a_type | move_of_the_result | method_in_an_arm) echo '(move kept).taken()`' ;;
    receiver_with_arguments) echo '(move kept).taken(...)`' ;;
    *) echo 'move ' ;;
  esac
}

# Every error names the local that has to be moved.
refused=0
for program in "$FIXTURES"/refused/*/*.elisa; do
  name="$(basename "$program" .elisa)"
  refused=$((refused + 1))
  if "$STAGE1" -emit obj -O0 -o "$WORK/$name.o" "$program" >"$WORK/out.txt" 2>&1; then
    fail "$name: accepted"
  elif ! errors | grep -q . || errors | grep -Fvq ' must be moved explicitly before '; then
    fail "$name: refused for another reason: $(errors | head -2)"
  elif ! errors | grep -Fq "write \`$(advice "$name")"; then
    fail "$name: the error does not say to write $(advice "$name"): $(errors | head -1)"
  fi
done

[[ "$accepted" -gt 0 && "$refused" -gt 0 ]] || fail "no programs in $FIXTURES"
[[ "$failures" -eq 0 ]] || { echo "unwritten owner smoke: $failures failure(s)" >&2; exit 1; }
echo "unwritten owner smoke OK: $accepted programs run, $refused refused"
