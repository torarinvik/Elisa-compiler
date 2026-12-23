#!/usr/bin/env bash
# A call answers for the contract of the function it runs, not for that of a namesake in another
# module, and a contract stays in force whatever namesakes there are.
#
# Usage: test/parity/contracts_and_proofs/contracts_and_refinements/namesake_contracts_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
PROGRAMS="$ROOT/test/repro/contracts_and_refinements/namesake_contracts"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-namesake-contracts.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { cat "$WORK/out.txt" >&2; echo "namesake contracts smoke: $1" >&2; exit 1; }

for source in "$PROGRAMS"/*.elisa; do
  name="$(basename "$source" .elisa)"
  checked=0
  "$STAGE1" -emit check "$source" >"$WORK/out.txt" 2>&1 || checked=$?
  case "$name" in
    *.neg)
      [[ "$checked" -ne 0 ]] || fail "$name is accepted"
      broken='precondition of "part" is violated'
      [[ "$name" != postcondition_* ]] || broken='postcondition of "used" could not be proven'
      # A place is reported with its columns and without.
      places="$(sed -nE "s/^.*\.elisa:([0-9]+).*$broken.*$/\1/p" "$WORK/out.txt" | sort -u | wc -l)"
      [[ "$places" -eq 1 ]] || fail "$name has not one broken contract"
      continue ;;
    unproven_*) unproven=1 ;;
    *) unproven=0 ;;
  esac
  [[ "$checked" -eq 0 ]] || fail "$name is refused"
  # A program built with optimization no longer checks the contract, so the warning has to be there.
  [[ "$(grep -c 'precondition of "part" could not be proven' "$WORK/out.txt")" -eq "$unproven" ]] || fail "$name does not have $unproven unproven contracts"
  for level in O0 O2; do
    "$STAGE1" "-$level" -emit exe -o "$WORK/program" "$source" >"$WORK/out.txt" 2>&1 || fail "$name is refused at $level"
    status=0
    ("$WORK/program") >"$WORK/out.txt" 2>&1 || status=$?
    if [[ "$unproven" -eq 1 && "$level" == O0 ]]; then
      [[ "$status" -ne 0 ]] && grep -q "precondition failed" "$WORK/out.txt" || fail "$name breaks a contract and runs on"
    else
      [[ "$status" -eq 0 ]] || fail "$name answers $status at $level"
    fi
  done
done
echo "namesake contracts smoke: OK"
