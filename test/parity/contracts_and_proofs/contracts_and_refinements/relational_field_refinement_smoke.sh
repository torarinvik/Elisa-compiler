#!/usr/bin/env bash
# A struct field refinement that names an earlier field (`limit: i64 where limit > first`) is
# proved at every write from the values the fields will hold: constants, a `raise ... if` guard,
# an `if` condition or a precondition. Writes that leave it unproved are rejected, a store to
# `first` included, and so are a copy that relies on the refinement of the fields it reads and
# float fields, where a failed `high <= low` does not mean `high > low`.
# gate-reporter: none
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
CASES="$ROOT/test/repro/contracts_and_refinements/relational_field_refinements"
source "$ROOT/test/parity/shared/run_timeout.sh"

[[ -x "$STAGE1" ]] || { echo "relational field refinement smoke: missing Stage1 compiler: $STAGE1" >&2; exit 2; }
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-relational-field-refinement.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() {
    echo "relational field refinement smoke: $1" >&2
    [[ $# -lt 2 ]] || cat "$2" >&2
    exit 1
}

for optimization in 0 2; do
    output="$WORK/proofs-O$optimization"
    "$STAGE1" -emit exe "-O$optimization" -o "$output" "$CASES/relational_field_refinement_proofs.pos.elisa" >"$output.log" 2>&1 ||
        fail "provable relational refinements were rejected at O$optimization" "$output.log"
    set +e
    elisa_run_timeout 10 "$output" >"$output.run.log" 2>&1
    run_status=$?
    set -e
    [[ "$run_status" -eq 10 ]] || fail "the accepted program exited $run_status at O$optimization, expected 10" "$output.run.log"
done

# Each rejected program reports exactly the listed lines and writes no object.
expect_unproven() {
    local name="$1" field="$2" owner="$3"; shift 3
    local log="$WORK/$name.log" object="$WORK/$name.o" line
    if "$STAGE1" -emit obj -O0 -o "$object" "$CASES/$name.neg.elisa" >"$log" 2>&1; then
        fail "$name compiled although it holds unproved writes" "$log"
    fi
    [[ ! -e "$object" ]] || fail "$name wrote an object despite its diagnostics" "$log"
    for line in "$@"; do
        grep -Eq "$name\.neg\.elisa:$line:[0-9]+-[0-9]+: where refinement on field \"$field\" of $owner could not be proven statically" "$log" ||
            fail "$name: no unproved-refinement diagnostic for $owner.$field on line $line" "$log"
    done
}

expect_unproven relational_field_refinement_no_proof limit Range 7
expect_unproven relational_field_refinement_writes limit Range 21 26 32 35 38 41 44
expect_unproven relational_field_refinement_writes stop Span 47
expect_unproven relational_field_refinement_writes high Real 51
count="$(grep -c "could not be proven statically" "$WORK/relational_field_refinement_writes.log" || true)"
[[ "$count" -eq 9 ]] || fail "relational_field_refinement_writes reported $count diagnostics, expected 9" "$WORK/relational_field_refinement_writes.log"

echo "relational field refinement smoke OK: guarded, branched and required relations proved at O0/O2; 10 unproved writes rejected"
