#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Fold comprehension forms (docs/language/types_and_control_flow/fold-comprehensions.md). The
# programs are in test/repro/control_flow_and_patterns/fold_forms:
#
#   fold_destructured_items.elisa    two loop variables: `enumerate()` positions, dict pairs
#   fold_several_accumulators.elisa  several accumulators, updated together, yielding a tuple
#   fold_early_stop.elisa            `while CONDITION` ends the walk early
#   fold_wildcard_item.elisa         a wildcard loop variable, in the eight-lane form too
#   fold_over_module_array.elisa     a fixed array at module level as the source: a `global` or a const
#   fold_accumulator_type.elisa      the type that the lanes add in
#   fold_total_stops.elisa           a sum that this type does not hold ends the program
#   fold_body_count_rejected.elisa   a fold needs one body for each accumulator
#
# Each accepted program checks its own results: stage1 builds it at -O0 and -O2 and it must
# exit 0. The rejected program must be refused with the body-count diagnostic.
# stage1 only: stage0 parses one loop variable, one accumulator and no `while` clause.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WRAPPER="$ROOT/scripts/elisac_stage1.sh"
PROGRAMS="$ROOT/test/repro/control_flow_and_patterns/fold_forms"
fail() { printf 'fold forms smoke FAILED: %s\n' "$1" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-fold-forms.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
ulimit -c 0 || true

accepted=0
for source in "$PROGRAMS"/*.elisa; do
    base="$(basename "$source" .elisa)"
    [[ "$base" == *_rejected || "$base" == *_stops ]] && continue
    for level in -O0 -O2; do
        bash "$WRAPPER" "$level" -emit exe -o "$WORK/$base" "$source" >"$WORK/$base.log" 2>&1 || fail "stage1 $level cannot build $base: $(grep -v 'warning:' "$WORK/$base.log" | head -5)"
        set +e
        "$WORK/$base"
        status=$?
        set -e
        [[ "$status" -eq 0 ]] || fail "$base ($level) exited $status"
    done
    accepted=$((accepted + 1))
done
[[ "$accepted" -ge 3 ]] || fail "expected at least 3 accepted programs, found $accepted"

for level in -O0 -O2; do
    bash "$WRAPPER" "$level" -emit exe -o "$WORK/stops" "$PROGRAMS/fold_total_stops.elisa" >"$WORK/stops.log" 2>&1 || fail "stage1 $level cannot build fold_total_stops: $(grep -v 'warning:' "$WORK/stops.log" | head -5)"
    status=0
    { "$WORK/stops"; } >/dev/null 2>&1 || status=$?
    [[ "$status" -gt 128 ]] || fail "fold_total_stops ($level) exited $status instead of stopping at the overflow"
done

rejected="$PROGRAMS/fold_body_count_rejected.elisa"
if bash "$WRAPPER" -emit exe -o "$WORK/rejected" "$rejected" >"$WORK/rejected.log" 2>&1; then
    fail "stage1 accepted a fold with fewer bodies than accumulators"
fi
grep -q 'a fold needs one body for each accumulator' "$WORK/rejected.log" || fail "the rejected fold has the wrong diagnostic: $(grep -v 'warning:' "$WORK/rejected.log" | head -3)"
echo "fold forms smoke OK: $accepted programs at -O0 and -O2, 1 rejected"
