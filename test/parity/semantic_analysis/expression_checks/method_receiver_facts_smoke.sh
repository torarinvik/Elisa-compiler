#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A guard that reads a parameter through a method call (`raise E if offset > output.len.i64() - 8`)
# is a fact about that parameter. Stage1 read a call's arguments but not its receiver, so it
# warned that the precondition of `write_word` could not be proven where Stage0 proves it.
# Neither compiler warns on test/parity/fixtures/method_receiver_facts/accepted.elisa, and
# both still warn on warned.elisa, whose guard says nothing about the offset.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/method_receiver_facts"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/method-receiver-facts.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "method receiver facts smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

# Runs COMPILER's analysis of the fixture NAME, keeping what it prints in NAME.COMPILER.log.
analyze() {
    local name="$1" compiler="$2"
    if [[ "$compiler" == stage0 ]]; then
        ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit semantic "$FIXTURES/$name.elisa" >"$WORK/$name.$compiler.log" 2>&1
    else
        "$STAGE1" -emit check "$FIXTURES/$name.elisa" >"$WORK/$name.$compiler.log" 2>&1
    fi
}

for compiler in stage0 stage1; do
    analyze accepted "$compiler" || fail "$compiler refused the guarded call"
    ! grep -q 'precondition of "write_word"' "$WORK/accepted.$compiler.log" || fail "$compiler did not take the method-call guard as a fact"
    # Stage0 refuses an unproven precondition; Stage1 still only warns, so its status is not compared.
    analyze warned "$compiler" || true
    grep -q 'precondition of "write_word" could not be proven' "$WORK/warned.$compiler.log" || fail "$compiler proved a precondition no guard establishes"
done

echo "method receiver facts smoke OK"
