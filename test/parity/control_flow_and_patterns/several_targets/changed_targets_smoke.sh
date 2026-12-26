#!/usr/bin/env bash
# A value of `first, second <- (…, …)` may be a call that changes its target. The compiler used to stop
# on it while it generated code. A target may also be a reference, whose new value used to be lost. Each
# program ends with the number of the first wrong step; the accepted assignments that only the check used
# to see are built here as well.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
PROGRAMS="$ROOT/test/repro/control_flow_and_patterns/loops_blocks_and_conditionals"
ACCEPTED="$ROOT/test/parity/fixtures/assignment_types/accepted.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-changed-targets.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "changed targets smoke FAIL: $1" >&2; exit 1; }

for level in -O0 -O2; do
    for program in changed_targets written_references; do
        bash "$STAGE1" "$level" -emit exe -o "$WORK/$program" "$PROGRAMS/$program.elisa" > "$WORK/build.log" 2>&1 \
            || { cat "$WORK/build.log" >&2; fail "no $program at $level"; }
        status=0
        "$WORK/$program" || status=$?
        [[ "$status" == 0 ]] || fail "$program: exit $status at $level"
    done
    bash "$STAGE1" "$level" -emit obj -o "$WORK/accepted.o" "$ACCEPTED" > "$WORK/build.log" 2>&1 \
        || { cat "$WORK/build.log" >&2; fail "no code for the accepted assignments at $level"; }
done
echo "changed targets smoke OK"
