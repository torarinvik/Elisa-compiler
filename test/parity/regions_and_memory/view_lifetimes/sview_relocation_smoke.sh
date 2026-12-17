#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
BAD="$ROOT/test/parity/fixtures/string_views/sview_chained_growth_stale.elisa"
OPTIONAL_BAD="$ROOT/test/parity/fixtures/string_views/sview_optional_chained_growth_stale.elisa"
GOOD="$ROOT/test/parity/fixtures/string_views/sview_unrelated_growth_live.elisa"
CROSS_FIELD_BAD="$ROOT/test/parity/fixtures/string_views/sview_cross_field_alias_stale.elisa"
DARRAY_ALIAS_BAD="$ROOT/test/parity/fixtures/string_views/sview_darray_copy_alias_stale.elisa"
AGGREGATE_BAD="$ROOT/test/repro/string_views/relocation_and_region_ties/sview_aggregate_field_after_growth.elisa"
AGGREGATE_COPY_BAD="$ROOT/test/repro/string_views/relocation_and_region_ties/sview_aggregate_copy_after_growth.elisa"
AGGREGATE_GOOD="$ROOT/test/parity/fixtures/string_views/sview_aggregate_field_unrelated_growth.elisa"
CLOSURE_BAD="$ROOT/test/repro/string_views/relocation_and_region_ties/sview_closure_after_growth.elisa"
CLOSURE_ASSIGNMENT_BAD="$ROOT/test/repro/string_views/relocation_and_region_ties/sview_closure_assignment_target_after_growth.elisa"
CLOSURE_GOOD="$ROOT/test/parity/fixtures/string_views/sview_closure_unrelated_growth_live.elisa"
CLOSURE_PARAM_SHADOW_GOOD="$ROOT/test/parity/fixtures/string_views/sview_closure_parameter_shadow_live.elisa"
CLOSURE_LOCAL_SHADOW_GOOD="$ROOT/test/parity/fixtures/string_views/sview_closure_local_shadow_live.elisa"
CLOSURE_SCALAR_GOOD="$ROOT/test/parity/fixtures/string_views/sview_closure_scalar_capture_unrelated_growth_live.elisa"
NULLABLE_POINTER_REF_GOOD="$ROOT/test/parity/fixtures/string_views/sview_nullable_pointer_ref_live.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-sview-relocation.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "sview relocation smoke FAIL: $1" >&2; exit 1; }

check_view_rejection() {
    local fixture="$1" expected="$2" label="$3" compiler="${4:-$STAGE1}" stage="${5:-stage1}"
    local optimization output log additional="${6:-}"
    for optimization in 0 2; do
        output="$WORK/$label-$stage-O$optimization.ll"
        log="$output.log"
        if "$compiler" -emit llvm "-O$optimization" -o "$output" "$fixture" >"$log" 2>&1; then
            fail "$stage accepted $label at O$optimization"
        fi
        rg -Fq "$expected" "$log" || fail "$stage rejected $label for an unrelated reason at O$optimization: $(tail -n 8 "$log")"
        if [[ -n "$additional" ]]; then
            rg -Fq "$additional" "$log" || fail "$stage missed $additional for $label at O$optimization"
        fi
        [[ ! -e "$output" ]] || fail "$stage emitted LLVM for $label at O$optimization"
    done
}

[[ -x "$STAGE0" ]] || fail "missing Stage0 compiler: $STAGE0"
[[ -x "$STAGE1" ]] || fail "missing Stage1 compiler: $STAGE1"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

for stage in stage0 stage1; do
    if [[ "$stage" == stage0 ]]; then compiler="$STAGE0"; else compiler="$STAGE1"; fi

    check_view_rejection "$ROOT/test/parity/fixtures/string_views/sview_byte_window_growth.elisa" \
        'storage dependency facts were invalidated by darray push of bytes' byte-window-growth "$compiler" "$stage"
    check_view_rejection "$ROOT/test/parity/fixtures/string_views/sview_byte_window_escape.elisa" \
        'reference into function-local storage' byte-window-escape "$compiler" "$stage"

    check_view_rejection "$ROOT/test/parity/fixtures/string_views/sview_byte_borrow_lifetime.elisa" \
        'storage dependency facts were invalidated by darray push of bytes' byte-borrow "$compiler" "$stage" \
        'reference into function-local storage'

    bad_output="$WORK/$stage-stale-view.ll"
    bad_log="$bad_output.log"
    if "$compiler" -emit llvm -O0 -o "$bad_output" "$BAD" >"$bad_log" 2>&1; then
        fail "$stage accepted an sview after its chained darray backing was grown"
    fi
    rg -Fq 'storage dependency facts were invalidated by darray push of bytes' "$bad_log" \
        || fail "$stage rejected the stale view for an unrelated reason: $(tail -n 8 "$bad_log")"
    [[ ! -e "$bad_output" ]] || fail "$stage emitted LLVM for a stale sview"

    optional_output="$WORK/$stage-stale-optional-view.ll"
    optional_log="$optional_output.log"
    if "$compiler" -emit llvm -O0 -o "$optional_output" "$OPTIONAL_BAD" >"$optional_log" 2>&1; then
        fail "$stage accepted a present optional sview after its chained backing was grown"
    fi
    rg -Fq 'storage dependency facts were invalidated by darray push of bytes' "$optional_log" \
        || fail "$stage rejected the optional stale view for an unrelated reason: $(tail -n 8 "$optional_log")"
    [[ ! -e "$optional_output" ]] || fail "$stage emitted LLVM for a stale optional sview"

    good_output="$WORK/$stage-stable-view.ll"
    good_log="$good_output.log"
    "$compiler" -emit llvm -O0 -o "$good_output" "$GOOD" >"$good_log" 2>&1 \
        || fail "$stage rejected a view whose backing was not mutated when an unrelated darray grew: $(tail -n 8 "$good_log")"
done

check_view_rejection "$CROSS_FIELD_BAD" 'storage dependency facts were invalidated by darray push of parser' cross-field-alias
check_view_rejection "$DARRAY_ALIAS_BAD" 'storage dependency facts were invalidated by darray push of alias' darray-copy-alias
check_view_rejection "$AGGREGATE_BAD" 'storage dependency facts were invalidated by darray push of values' aggregate-field-alias
check_view_rejection "$AGGREGATE_COPY_BAD" 'storage dependency facts were invalidated by darray push of values' nested-aggregate-copy-alias
check_view_rejection "$CLOSURE_BAD" 'storage dependency facts were invalidated by darray push of values' closure-captured-view-alias
check_view_rejection "$CLOSURE_ASSIGNMENT_BAD" 'storage dependency facts were invalidated by darray push of values' closure-assignment-target-capture

for optimization in 0 2; do
    pointer_ref_output="$WORK/nullable-pointer-ref-O$optimization.ll"
    pointer_ref_log="$pointer_ref_output.log"
    "$STAGE1" -emit llvm "-O$optimization" -o "$pointer_ref_output" "$NULLABLE_POINTER_REF_GOOD" >"$pointer_ref_log" 2>&1 \
        || fail "Stage1 rejected a live pointer view after forwarding its nullable pointer through a mutable reference at O$optimization: $(tail -n 8 "$pointer_ref_log")"

    aggregate_good_output="$WORK/aggregate-unrelated-growth-O$optimization.ll"
    aggregate_good_log="$aggregate_good_output.log"
    "$STAGE1" -emit llvm "-O$optimization" -o "$aggregate_good_output" "$AGGREGATE_GOOD" >"$aggregate_good_log" 2>&1 \
        || fail "Stage1 rejected an aggregate-held view when only an unrelated darray grew at O$optimization: $(tail -n 8 "$aggregate_good_log")"
    for closure_control in "$CLOSURE_GOOD" "$CLOSURE_PARAM_SHADOW_GOOD" "$CLOSURE_SCALAR_GOOD" "$CLOSURE_LOCAL_SHADOW_GOOD"; do
        closure_output="$WORK/closure-control-$(basename "$closure_control").O$optimization.ll"
        closure_log="$closure_output.log"
        "$STAGE1" -emit llvm "-O$optimization" -o "$closure_output" "$closure_control" >"$closure_log" 2>&1 \
            || fail "Stage1 rejected a closure whose captured storage is live or shadowed at O$optimization: $(tail -n 8 "$closure_log")"
    done
done

echo "sview relocation smoke OK: stale closure captures and assignment targets invalidate after backing growth; unrelated growth, scalar captures, and parameter shadows stay live; body-local shadows do not trigger stale-view diagnostics"
