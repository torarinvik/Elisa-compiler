#!/usr/bin/env bash
# Generic handlers: one declaration serves several instantiations of its effect, immediate
# and resumable; a generic helper performing the effect at its own type parameter is routed
# to each installation by type; function-typed captures take named functions and lambdas; a
# type parameter the handled effect does not determine, and a reference capture given a
# copy, are refused. Each program runs at -O0 and -O2.
#
# Usage: test/parity/effects_and_concurrency/effects/generic_handler_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
FIXTURES="$REPO_ROOT/test/fixtures/effects"
work="$(mktemp -d "${TMPDIR:-/tmp}/generic-handler.XXXXXX")"
trap 'rm -rf "$work"' EXIT

for program in generic_handler_immediate generic_handler_resumable generic_helper_generic_effect handler_function_capture; do
  for level in -O0 -O2; do
    "$ELISAC" "$level" -emit exe -o "$work/$program" "$FIXTURES/handler_declarations/$program.elisa" > "$work/out.txt" 2>&1 || {
      echo "FAIL $program $level: rejected" >&2; cat "$work/out.txt" >&2; exit 1; }
    status=0
    "$work/$program" || status=$?
    [ "$status" -eq 0 ] || { echo "FAIL $program $level: exited $status" >&2; exit 1; }
  done
done

if "$ELISAC" -emit obj -o "$work/refused.o" "$FIXTURES/negative/generic_handler_undetermined.neg.elisa" > "$work/out.txt" 2>&1; then
  echo "FAIL generic_handler_undetermined: accepted" >&2; exit 1
fi
grep -qF 'type parameter "Extra" of handler "Drop" is not an argument of the effect it handles, so no installation can determine it' "$work/out.txt" || {
  echo "FAIL generic_handler_undetermined: wrong diagnostic" >&2; cat "$work/out.txt" >&2; exit 1; }
if "$ELISAC" -emit obj -o "$work/refused.o" "$FIXTURES/negative/handler_capture_copy.neg.elisa" > "$work/out.txt" 2>&1; then
  echo "FAIL handler_capture_copy: accepted" >&2; exit 1
fi
grep -qF 'handler_capture_copy.neg.elisa:12: variable "__handler_capture__Counting__' "$work/out.txt" && grep -qF 'expects usize&, got usize' "$work/out.txt" || {
  echo "FAIL handler_capture_copy: wrong diagnostic" >&2; cat "$work/out.txt" >&2; exit 1; }
echo "generic handler smoke OK: immediate and resumable instantiations, generic helpers, function captures, undetermined parameters and copied reference captures refused"
