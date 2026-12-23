#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
source "$ROOT/test/parity/shared/run_timeout.sh"

[[ -x "$STAGE1" ]] || { echo "destroyed view lifetime smoke: missing stage1 compiler: $STAGE1" >&2; exit 2; }
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-destroyed-view.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
ulimit -c 0 || true

BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/sview_region_use_after_destroy.elisa"
GENERIC_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/region_generic_struct_signature.elisa"
MULTI_GENERIC_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/region_multiple_generic_dependencies.elisa"
GENERIC_ALIAS_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_generic_region_alias_reset_leak.elisa"
POOL_PROJECTION_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/region_pool_projection_after_destroy.elisa"
POOL_PRIMITIVE_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/region_pool_primitive_after_destroy.elisa"
JSON_HANDLE_BAD="$ROOT/test/repro/regions_and_arenas/arena_use_after_free/json_handle_after_arena_free.elisa"
JSON_REGION_MISMATCH_BAD="$ROOT/test/repro/regions_and_arenas/arena_use_after_free/json_handle_region_mismatch.elisa"
SHADOW_REBIND_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/shadowed_region_generic_rebind.elisa"
OPTIONAL_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/sview_optional_region_use_after_destroy.elisa"
SHADOW_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/region_shadow_inner_use_after_destroy.elisa"
JSON_VIEW_BAD="$ROOT/test/repro/regions_and_arenas/arena_use_after_free/json_view_after_arena_free.elisa"
ARENA_VIEW_BAD="$ROOT/test/repro/regions_and_arenas/arena_use_after_free/manual_arena_free_use_after_region.elisa"
ARENA_OWNER_SHADOW_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_owner_shadow_reset_leak.elisa"
ARENA_OWNER_SHADOW_GOOD="$ROOT/test/parity/fixtures/view_lifetimes/arena_owner_shadow_reset_live.elisa"
ARENA_ALIAS_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_alias_reset_leak.elisa"
ARENA_ALIAS_RESET_GOOD="$ROOT/test/parity/fixtures/view_lifetimes/arena_alias_reset_live.elisa"
ARENA_ALIAS_REBIND_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_alias_rebind_reset_leak.elisa"
ARENA_ALIAS_REBIND_RESET_GOOD="$ROOT/test/parity/fixtures/view_lifetimes/arena_alias_rebind_reset_live.elisa"
ARENA_ALIAS_CONDITIONAL_REBIND_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_alias_conditional_rebind_reset_leak.elisa"
ARENA_ALIAS_COPY_CONDITIONAL_REBIND_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_alias_copy_conditional_rebind_reset_leak.elisa"
ARENA_ALIAS_CONTROL_JOIN_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_alias_control_join_reset_leaks.elisa"
ARENA_ALIAS_GUARDED_MATCH_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_alias_guarded_match_rebind_reset_leak.elisa"
ARENA_ALIAS_CONDITIONAL_REBIND_LIVE="$ROOT/test/parity/fixtures/view_lifetimes/arena_alias_conditional_rebind_unrelated_live.elisa"
ARENA_ALIAS_BOTH_IF_ARMS_LIVE="$ROOT/test/parity/fixtures/view_lifetimes/arena_alias_both_if_arms_rebind_live.elisa"
ARENA_ALIAS_EXHAUSTIVE_MATCH_LIVE="$ROOT/test/parity/fixtures/view_lifetimes/arena_alias_exhaustive_match_rebind_live.elisa"
ARENA_HELPER_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_helper_reset_leak.elisa"
ARENA_HELPER_RESET_GOOD="$ROOT/test/parity/fixtures/view_lifetimes/arena_helper_reset_live.elisa"
ARENA_QUALIFIED_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_qualified_reset_wrapper_leak.elisa"
ARENA_QUALIFIED_OWNER_COLLISION_GOOD="$ROOT/test/parity/fixtures/view_lifetimes/arena_qualified_nonreset_same_leaf_live.elisa"
ARENA_QUALIFIED_ALIAS_OWNER_COLLISION_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_qualified_alias_owner_collision.elisa"
ARENA_REGION_TIED_AGGREGATE_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_region_tied_aggregate_return_leak.elisa"
ARENA_NAMED_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_named_reset_leak.elisa"
ARENA_NAMED_RESET_GOOD="$ROOT/test/parity/fixtures/view_lifetimes/arena_named_reset_live.elisa"
ARENA_OPAQUE_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_opaque_reset_leak.elisa"
ARENA_CALLBACK_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_callback_reset_leak.elisa"
ARENA_FORWARDED_CALLBACK_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_forwarded_callback_reset_leak.elisa"
ARENA_CAPTURED_CALLBACK_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_captured_callback_reset_leak.elisa"
ARENA_STATIC_EFFECT_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_static_effect_capture_reset_leak.elisa"
ARENA_CLOSURE_ALIAS_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_use_after_free/arena_closure_alias_after_free.elisa"
ARENA_CLOSURE_ASSIGNMENT_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_use_after_free/arena_closure_assignment_after_free.elisa"
ARENA_RETURNED_CLOSURE_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_use_after_free/arena_returned_closure_after_free.elisa"
ARENA_CLOSURE_INTERNAL_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_use_after_free/arena_closure_internal_reset_then_read.elisa"
INLINE_CLOSURE_STALE_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/sview_region_inline_callback_after_destroy.elisa"
ARENA_TUPLE_CLOSURE_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_use_after_free/arena_tuple_closure_after_free.elisa"
ARENA_CAPTURED_CLOSURE_LIVE="$ROOT/test/parity/fixtures/view_lifetimes/arena_captured_closure_live.elisa"
CONDITION_IF_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/sview_region_condition_after_destroy.elisa"
CONDITION_WHILE_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/sview_region_while_condition_after_destroy.elisa"
CONDITION_FOR_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/sview_region_for_iterable_after_destroy.elisa"
CONDITION_MATCH_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/sview_region_match_scrutinee_after_destroy.elisa"
VALUE_BLOCK_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/sview_region_value_block_after_destroy.elisa"
VALUE_MATCH_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/sview_region_match_value_after_destroy.elisa"
VALUE_BLOCK_READ_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/sview_region_value_block_read_after_destroy.elisa"
VALUE_MATCH_READ_BAD="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/sview_region_match_read_after_destroy.elisa"
ARENA_BLOCK_RESET_BAD="$ROOT/test/repro/regions_and_arenas/arena_reset_leaks/arena_block_expression_reset_leak.elisa"
GOOD="$ROOT/test/parity/fixtures/view_lifetimes/sview_region_live_use.elisa"
SHADOW_GOOD="$ROOT/test/parity/fixtures/view_lifetimes/region_shadow_outer_live_use.elisa"
LAST_USE="$ROOT/test/repro/regions_and_arenas/destroyed_region_views/sview_region_last_use_before_destroy.elisa"

cat > "$WORK/sized-region-payload.elisa" <<'ELISA'
struct Cell:
    number: i32

enum Entry:
    Link(cell: Cell&)

def main() -> i32 can[Memory.Allocate, Abort.Panic]:
    region scratch(1024)
    cell: Cell& @scratch = new[scratch] Cell{number: 4}
    entries: Entry[1] = [Entry.Link(cell)]
    destroy scratch
    match entries[0]:
        Entry.Link(value):
            0 if value.number == 4 else 1
ELISA
sed '/^    destroy scratch$/d' "$WORK/sized-region-payload.elisa" > "$WORK/live-sized-region-payload.elisa"

for optimization in 0 2; do
    for strategy in default fixed; do
        input="$WORK/sized-region-payload.elisa"
        if [[ "$strategy" == fixed ]]; then
            input="$WORK/fixed-region-payload.elisa"
            sed 's/region scratch(1024)/region scratch(1024) using fixed/' "$WORK/sized-region-payload.elisa" > "$input"
        fi
        packed_output="$WORK/region-payload-$strategy-O$optimization.o"
        if "$STAGE1" -emit obj "-O$optimization" -o "$packed_output" "$input" > "$WORK/packed-region.log" 2>&1; then
            echo "accepted a borrowed enum array after destroying its $strategy backing region" >&2
            exit 1
        fi
        [[ ! -e "$packed_output" ]] || failed_here
        rg -Fq 'value "entries" cannot be used: region dependency facts were invalidated by destroy of region "scratch"' "$WORK/packed-region.log" || {
            cat "$WORK/packed-region.log" >&2
            exit 1
        }
    done
    "$STAGE1" -emit exe "-O$optimization" -o "$WORK/live-sized-O$optimization" "$WORK/live-sized-region-payload.elisa"
    "$WORK/live-sized-O$optimization"

    bad_output="$WORK/bad-O$optimization"
    bad_log="$bad_output.log"
    if "$STAGE1" -emit exe "-O$optimization" -o "$bad_output" "$BAD" >"$bad_log" 2>&1; then
        echo "destroyed view lifetime smoke: Stage1 accepted a copied view after its region was destroyed at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "scratch"' "$bad_log" || {
        echo "destroyed view lifetime smoke: missing destroyed-region diagnostic at O$optimization" >&2
        cat "$bad_log" >&2
        exit 1
    }
    [[ ! -e "$bad_output" ]] || { echo "destroyed view lifetime smoke: wrote executable for rejected stale view at O$optimization" >&2; exit 1; }

    generic_output="$WORK/generic-wrapper-O$optimization"
    generic_log="$generic_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$generic_output.ll" "$GENERIC_BAD" >"$generic_log" 2>&1; then
        echo "destroyed view lifetime smoke: Stage1 accepted a generic region-carrying wrapper after its region was destroyed at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "scratch"' "$generic_log" || {
        echo "destroyed view lifetime smoke: generic wrapper rejection lost its region dependency at O$optimization" >&2
        cat "$generic_log" >&2
        exit 1
    }
    [[ ! -e "$generic_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a rejected generic wrapper at O$optimization" >&2; exit 1; }

    pool_projection_output="$WORK/region-pool-projection-O$optimization"
    pool_projection_log="$pool_projection_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$pool_projection_output.ll" "$POOL_PROJECTION_BAD" >"$pool_projection_log" 2>&1; then
        echo "destroyed view lifetime smoke: accepted a copied heap-qualified field pointer after its source region was destroyed at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'value "ptr" cannot be used: region dependency facts were invalidated by destroy of region "scratch"' "$pool_projection_log" || {
        echo "destroyed view lifetime smoke: copied heap-qualified field pointer lost its source-region dependency at O$optimization" >&2
        cat "$pool_projection_log" >&2
        exit 1
    }
    [[ ! -e "$pool_projection_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a rejected region-pool projection at O$optimization" >&2; exit 1; }

    pool_primitive_output="$WORK/region-pool-primitive-O$optimization"
    pool_primitive_log="$pool_primitive_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$pool_primitive_output.ll" "$POOL_PRIMITIVE_BAD" >"$pool_primitive_log" 2>&1; then
        echo "destroyed view lifetime smoke: accepted a RegionPool[Pooled] handle or copied pointer after destroying its backing arena at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'value "handle" cannot be used: region dependency facts were invalidated by destroy of region "scratch"' "$pool_primitive_log" || {
        echo "destroyed view lifetime smoke: RegionPool/Pooled direct use lost its arena dependency at O$optimization" >&2
        cat "$pool_primitive_log" >&2
        exit 1
    }
    rg -Fq 'value "ptr" cannot be used: region dependency facts were invalidated by destroy of region "scratch"' "$pool_primitive_log" || {
        echo "destroyed view lifetime smoke: RegionPool/Pooled projection copy lost its arena dependency at O$optimization" >&2
        cat "$pool_primitive_log" >&2
        exit 1
    }
    [[ ! -e "$pool_primitive_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a rejected primitive region-pool handle at O$optimization" >&2; exit 1; }

    multi_generic_output="$WORK/multiple-generic-O$optimization"
    multi_generic_log="$multi_generic_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$multi_generic_output.ll" "$MULTI_GENERIC_BAD" >"$multi_generic_log" 2>&1; then
        echo "destroyed view lifetime smoke: Stage1 accepted the first of two stale generic region dependencies at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "first"' "$multi_generic_log" || {
        echo "destroyed view lifetime smoke: multiple generic dependencies lost the destroyed first region at O$optimization" >&2
        cat "$multi_generic_log" >&2
        exit 1
    }
    [[ ! -e "$multi_generic_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a rejected multi-region wrapper at O$optimization" >&2; exit 1; }

    generic_alias_reset_output="$WORK/generic-alias-reset-O$optimization"
    generic_alias_reset_log="$generic_alias_reset_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$generic_alias_reset_output.ll" "$GENERIC_ALIAS_RESET_BAD" >"$generic_alias_reset_log" 2>&1; then
        echo "destroyed view lifetime smoke: accepted a generic view after resetting an arena whose region may alias the view region at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region' "$generic_alias_reset_log" || {
        echo "destroyed view lifetime smoke: generic arena reset lost the possibly aliased view region at O$optimization" >&2
        cat "$generic_alias_reset_log" >&2
        exit 1
    }
    [[ ! -e "$generic_alias_reset_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a generic view after possibly-aliasing arena reset at O$optimization" >&2; exit 1; }

    json_output="$WORK/json-handle-O$optimization"
    json_log="$json_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$json_output.ll" "$JSON_HANDLE_BAD" >"$json_log" 2>&1; then
        echo "destroyed view lifetime smoke: accepted JSON handle access after its backing arena was freed at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "arena"' "$json_log" || {
        echo "destroyed view lifetime smoke: JSON handle rejection lost its arena dependency at O$optimization" >&2
        cat "$json_log" >&2
        exit 1
    }
    [[ ! -e "$json_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a rejected stale JSON handle at O$optimization" >&2; exit 1; }

    json_mismatch_output="$WORK/json-handle-region-mismatch-O$optimization"
    json_mismatch_log="$json_mismatch_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$json_mismatch_output.ll" "$JSON_REGION_MISMATCH_BAD" >"$json_mismatch_log" 2>&1; then
        echo "destroyed view lifetime smoke: accepted a JSON handle parameterized by a different arena at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'variable "value" expects JsonValueHandle, got JsonValueHandle' "$json_mismatch_log" || {
        echo "destroyed view lifetime smoke: cross-arena generic return lost its source lifetime at O$optimization" >&2
        cat "$json_mismatch_log" >&2
        exit 1
    }
    [[ ! -e "$json_mismatch_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a rejected cross-arena JSON handle at O$optimization" >&2; exit 1; }

    shadow_rebind_output="$WORK/shadowed-region-generic-rebind-O$optimization"
    shadow_rebind_log="$shadow_rebind_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$shadow_rebind_output.ll" "$SHADOW_REBIND_BAD" >"$shadow_rebind_log" 2>&1; then
        echo "destroyed view lifetime smoke: accepted rebinding an outer generic handle to an inner same-name region at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'Box' "$shadow_rebind_log" || {
        echo "destroyed view lifetime smoke: same-name region rebind rejection did not report a structural type mismatch at O$optimization" >&2
        cat "$shadow_rebind_log" >&2
        exit 1
    }
    [[ ! -e "$shadow_rebind_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a rejected cross-region rebind at O$optimization" >&2; exit 1; }

    optional_output="$WORK/optional-view-after-destroy-O$optimization"
    optional_log="$optional_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$optional_output.ll" "$OPTIONAL_BAD" >"$optional_log" 2>&1; then
        echo "destroyed view lifetime smoke: accepted a present optional view after its region was destroyed at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "scratch"' "$optional_log" || {
        echo "destroyed view lifetime smoke: optional view rejection lost its backing-region dependency at O$optimization" >&2
        cat "$optional_log" >&2
        exit 1
    }
    [[ ! -e "$optional_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a rejected optional stale view at O$optimization" >&2; exit 1; }

    shadow_bad_output="$WORK/shadow-inner-after-destroy-O$optimization"
    shadow_bad_log="$shadow_bad_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$shadow_bad_output.ll" "$SHADOW_BAD" >"$shadow_bad_log" 2>&1; then
        echo "destroyed view lifetime smoke: accepted an inner shadowed-region view after destroy at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "r"' "$shadow_bad_log" || {
        echo "destroyed view lifetime smoke: inner shadowed-region rejection lost its region identity at O$optimization" >&2
        cat "$shadow_bad_log" >&2
        exit 1
    }
    [[ ! -e "$shadow_bad_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a rejected shadowed-region use at O$optimization" >&2; exit 1; }

    json_view_output="$WORK/json-view-after-arena-free-O$optimization"
    json_view_log="$json_view_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$json_view_output.ll" "$JSON_VIEW_BAD" >"$json_view_log" 2>&1; then
        echo "destroyed view lifetime smoke: Stage1 accepted a copied JSON string view after its arena was freed at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "arena"' "$json_view_log" || {
        echo "destroyed view lifetime smoke: JSON string view rejection lost its freed arena dependency at O$optimization" >&2
        cat "$json_view_log" >&2
        exit 1
    }
    [[ ! -e "$json_view_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a rejected post-free JSON view at O$optimization" >&2; exit 1; }

    arena_view_output="$WORK/view-after-arena-free-O$optimization"
    arena_view_log="$arena_view_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$arena_view_output.ll" "$ARENA_VIEW_BAD" >"$arena_view_log" 2>&1; then
        echo "destroyed view lifetime smoke: Stage1 accepted an explicitly arena-bound view after arena_free at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "arena"' "$arena_view_log" || {
        echo "destroyed view lifetime smoke: explicit arena-bound view rejection lost the arena dependency at O$optimization" >&2
        cat "$arena_view_log" >&2
        exit 1
    }
    [[ ! -e "$arena_view_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a rejected arena-bound view at O$optimization" >&2; exit 1; }

    arena_owner_shadow_output="$WORK/arena-owner-shadow-reset-O$optimization"
    arena_owner_shadow_log="$arena_owner_shadow_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$arena_owner_shadow_output.ll" "$ARENA_OWNER_SHADOW_BAD" >"$arena_owner_shadow_log" 2>&1; then
        echo "destroyed view lifetime smoke: accepted an outer view after reset through its same-name Arena& owner at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "alloc"' "$arena_owner_shadow_log" || {
        echo "destroyed view lifetime smoke: same-name Arena& owner reset lost the outer region identity at O$optimization" >&2
        cat "$arena_owner_shadow_log" >&2
        exit 1
    }
    [[ ! -e "$arena_owner_shadow_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for an outer stale view after same-name owner reset at O$optimization" >&2; exit 1; }

    arena_owner_shadow_live_output="$WORK/arena-owner-shadow-reset-live-O$optimization"
    arena_owner_shadow_live_log="$arena_owner_shadow_live_output.log"
    "$STAGE1" -emit exe "-O$optimization" -o "$arena_owner_shadow_live_output" "$ARENA_OWNER_SHADOW_GOOD" >"$arena_owner_shadow_live_log" 2>&1 || {
        echo "destroyed view lifetime smoke: rejected an outer view after only the inner same-name owner was reset at O$optimization" >&2
        cat "$arena_owner_shadow_live_log" >&2
        exit 1
    }
    set +e
    elisa_run_timeout 10 "$arena_owner_shadow_live_output" >"$arena_owner_shadow_live_log.run" 2>&1
    run_status=$?
    set -e
    [[ "$run_status" -eq 65 ]] || {
        echo "destroyed view lifetime smoke: live outer view returned $run_status at O$optimization, expected 65" >&2
        cat "$arena_owner_shadow_live_log.run" >&2
        exit 1
    }

    source "$ROOT/test/parity/regions_and_memory/view_lifetimes/destroyed_view_arena_reset_cases.sh"

    closure_internal_output="$WORK/closure-internal-reset-O$optimization"
    closure_internal_log="$closure_internal_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$closure_internal_output.ll" "$ARENA_CLOSURE_INTERNAL_RESET_BAD" >"$closure_internal_log" 2>&1; then
        echo "destroyed view lifetime smoke: emitted LLVM for a closure that resets its captured arena before reading its captured view at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "alloc"' "$closure_internal_log" || {
        echo "destroyed view lifetime smoke: closure-internal reset rejection lost its captured arena dependency at O$optimization" >&2
        cat "$closure_internal_log" >&2
        exit 1
    }
    [[ ! -e "$closure_internal_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM after rejecting a closure-internal stale read at O$optimization" >&2; exit 1; }

    inline_closure_output="$WORK/inline-closure-stale-O$optimization"
    inline_closure_log="$inline_closure_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$inline_closure_output.ll" "$INLINE_CLOSURE_STALE_BAD" >"$inline_closure_log" 2>&1; then
        echo "destroyed view lifetime smoke: emitted LLVM for an inline callback capturing a destroyed view at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "scratch"' "$inline_closure_log" || {
        echo "destroyed view lifetime smoke: inline callback rejection lost its captured region at O$optimization" >&2
        cat "$inline_closure_log" >&2
        exit 1
    }
    [[ ! -e "$inline_closure_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM after rejecting an inline stale callback at O$optimization" >&2; exit 1; }

    captured_closure_live_output="$WORK/captured-closure-live-O$optimization"
    captured_closure_live_log="$captured_closure_live_output.log"
    "$STAGE1" -emit exe "-O$optimization" -o "$captured_closure_live_output" "$ARENA_CAPTURED_CLOSURE_LIVE" >"$captured_closure_live_log" 2>&1 || {
        echo "destroyed view lifetime smoke: rejected a closure called while its captured arena was live, despite freeing only an unrelated arena, at O$optimization" >&2
        cat "$captured_closure_live_log" >&2
        exit 1
    }
    set +e
    elisa_run_timeout 10 "$captured_closure_live_output" >"$captured_closure_live_log.run" 2>&1
    run_status=$?
    set -e
    [[ "$run_status" -eq 65 ]] || {
        echo "destroyed view lifetime smoke: live captured-closure control returned $run_status at O$optimization, expected 65" >&2
        cat "$captured_closure_live_log.run" >&2
        exit 1
    }

    for condition_case in if while for match; do
        case "$condition_case" in
            if) condition_source="$CONDITION_IF_BAD" ;;
            while) condition_source="$CONDITION_WHILE_BAD" ;;
            for) condition_source="$CONDITION_FOR_BAD" ;;
            match) condition_source="$CONDITION_MATCH_BAD" ;;
        esac
        condition_output="$WORK/condition-$condition_case-O$optimization"
        condition_log="$condition_output.log"
        if "$STAGE1" -emit llvm "-O$optimization" -o "$condition_output.ll" "$condition_source" >"$condition_log" 2>&1; then
            echo "destroyed view lifetime smoke: accepted a stale view used only in a $condition_case condition/iterable at O$optimization" >&2
            exit 1
        fi
        rg -Fq 'region dependency facts were invalidated by destroy of region "alloc"' "$condition_log" || {
            echo "destroyed view lifetime smoke: stale $condition_case expression lost its destroyed-region diagnostic at O$optimization" >&2
            cat "$condition_log" >&2
            exit 1
        }
        [[ ! -e "$condition_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM after rejecting a stale $condition_case expression at O$optimization" >&2; exit 1; }
    done

    for value_case in block match; do
        case "$value_case" in
            block) value_source="$VALUE_BLOCK_BAD" ;;
            match) value_source="$VALUE_MATCH_BAD" ;;
        esac
        value_output="$WORK/value-$value_case-O$optimization"
        value_log="$value_output.log"
        if "$STAGE1" -emit llvm "-O$optimization" -o "$value_output.ll" "$value_source" >"$value_log" 2>&1; then
            echo "destroyed view lifetime smoke: accepted a view derived through a $value_case value expression after its region was destroyed at O$optimization" >&2
            exit 1
        fi
        rg -Fq 'region dependency facts were invalidated by destroy of region "scratch"' "$value_log" || {
            echo "destroyed view lifetime smoke: stale $value_case result lost its destroyed-region diagnostic at O$optimization" >&2
            cat "$value_log" >&2
            exit 1
        }
        [[ ! -e "$value_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM after rejecting a stale $value_case result at O$optimization" >&2; exit 1; }
    done

    for read_case in block match; do
        case "$read_case" in
            block) read_source="$VALUE_BLOCK_READ_BAD" ;;
            match) read_source="$VALUE_MATCH_READ_BAD" ;;
        esac
        read_output="$WORK/value-read-$read_case-O$optimization"
        read_log="$read_output.log"
        if "$STAGE1" -emit llvm "-O$optimization" -o "$read_output.ll" "$read_source" >"$read_log" 2>&1; then
            echo "destroyed view lifetime smoke: accepted a stale read nested in a scalar-valued $read_case expression at O$optimization" >&2
            exit 1
        fi
        rg -Fq 'region dependency facts were invalidated by destroy of region "scratch"' "$read_log" || {
            echo "destroyed view lifetime smoke: nested $read_case read lost its destroyed-region diagnostic at O$optimization" >&2
            cat "$read_log" >&2
            exit 1
        }
        [[ ! -e "$read_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM after rejecting a nested stale $read_case read at O$optimization" >&2; exit 1; }
    done

    arena_block_reset_output="$WORK/arena-block-reset-O$optimization"
    arena_block_reset_log="$arena_block_reset_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$arena_block_reset_output.ll" "$ARENA_BLOCK_RESET_BAD" >"$arena_block_reset_log" 2>&1; then
        echo "destroyed view lifetime smoke: accepted a stale view after a reset hidden in a block expression at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "alloc"' "$arena_block_reset_log" || {
        echo "destroyed view lifetime smoke: block-expression reset lost its owner dependency at O$optimization" >&2
        cat "$arena_block_reset_log" >&2
        exit 1
    }
    [[ ! -e "$arena_block_reset_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM after rejecting a block-expression stale view at O$optimization" >&2; exit 1; }

    for invalidation in reset rewind; do
        invalidation_source="$ROOT/test/repro/regions_and_arenas/arena_use_after_free/manual_arena_${invalidation}_use_after_region.elisa"
        invalidation_output="$WORK/view-after-arena-${invalidation}-O$optimization"
        invalidation_log="$invalidation_output.log"
        if "$STAGE1" -emit llvm "-O$optimization" -o "$invalidation_output.ll" "$invalidation_source" >"$invalidation_log" 2>&1; then
            echo "destroyed view lifetime smoke: Stage1 accepted an arena-bound view after arena_${invalidation} at O$optimization" >&2
            exit 1
        fi
        rg -Fq 'region dependency facts were invalidated by destroy of region "arena"' "$invalidation_log" || {
            echo "destroyed view lifetime smoke: arena_${invalidation} rejection lost the arena dependency at O$optimization" >&2
            cat "$invalidation_log" >&2
            exit 1
        }
        [[ ! -e "$invalidation_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM after rejected arena_${invalidation} use at O$optimization" >&2; exit 1; }
    done

    good_output="$WORK/good-O$optimization"
    good_log="$good_output.log"
    "$STAGE1" -emit exe "-O$optimization" -o "$good_output" "$GOOD" >"$good_log" 2>&1 || {
        echo "destroyed view lifetime smoke: rejected a live region-backed view at O$optimization" >&2
        cat "$good_log" >&2
        exit 1
    }
    set +e
    elisa_run_timeout 10 "$good_output" >"$good_log.run" 2>&1
    run_status=$?
    set -e
    [[ "$run_status" -eq 1 ]] || {
        echo "destroyed view lifetime smoke: live view returned $run_status at O$optimization, expected length 1" >&2
        cat "$good_log.run" >&2
        exit 1
    }

    last_use_output="$WORK/last-use-O$optimization"
    last_use_log="$last_use_output.log"
    "$STAGE1" -emit exe "-O$optimization" -o "$last_use_output" "$LAST_USE" >"$last_use_log" 2>&1 || {
        echo "destroyed view lifetime smoke: rejected a view whose last use precedes destroy at O$optimization" >&2
        cat "$last_use_log" >&2
        exit 1
    }
    set +e
    elisa_run_timeout 10 "$last_use_output" >"$last_use_log.run" 2>&1
    run_status=$?
    set -e
    [[ "$run_status" -eq 0 ]] || {
        echo "destroyed view lifetime smoke: last-use-before-destroy control returned $run_status at O$optimization" >&2
        cat "$last_use_log.run" >&2
        exit 1
    }

    optional_good_output="$WORK/optional-view-live-O$optimization"
    optional_good_log="$optional_good_output.log"
    "$STAGE1" -emit exe "-O$optimization" -o "$optional_good_output" "$ROOT/test/parity/fixtures/view_lifetimes/sview_optional_region_live_use.elisa" >"$optional_good_log" 2>&1 || {
        echo "destroyed view lifetime smoke: rejected a present optional view used before destroy, or an absent optional afterward at O$optimization" >&2
        cat "$optional_good_log" >&2
        exit 1
    }
    set +e
    elisa_run_timeout 10 "$optional_good_output" >"$optional_good_log.run" 2>&1
    run_status=$?
    set -e
    [[ "$run_status" -eq 0 ]] || {
        echo "destroyed view lifetime smoke: optional live/absent control returned $run_status at O$optimization" >&2
        cat "$optional_good_log.run" >&2
        exit 1
    }

    shadow_good_output="$WORK/shadow-outer-live-O$optimization"
    shadow_good_log="$shadow_good_output.log"
    "$STAGE1" -emit exe "-O$optimization" -o "$shadow_good_output" "$SHADOW_GOOD" >"$shadow_good_log" 2>&1 || {
        echo "destroyed view lifetime smoke: rejected an outer value after an inner same-name region was destroyed at O$optimization" >&2
        cat "$shadow_good_log" >&2
        exit 1
    }
    set +e
    elisa_run_timeout 10 "$shadow_good_output" >"$shadow_good_log.run" 2>&1
    run_status=$?
    set -e
    [[ "$run_status" -eq 0 ]] || {
        echo "destroyed view lifetime smoke: outer shadowed-region control returned $run_status at O$optimization" >&2
        cat "$shadow_good_log.run" >&2
        exit 1
    }

    shadow_rebind_good_output="$WORK/shadowed-region-generic-rebind-live-O$optimization"
    shadow_rebind_good_log="$shadow_rebind_good_output.log"
    "$STAGE1" -emit exe "-O$optimization" -o "$shadow_rebind_good_output" "$ROOT/test/parity/fixtures/view_lifetimes/shadowed_region_generic_rebind_live.elisa" >"$shadow_rebind_good_log" 2>&1 || {
        echo "destroyed view lifetime smoke: rejected a same-region generic handle rebind at O$optimization" >&2
        cat "$shadow_rebind_good_log" >&2
        exit 1
    }
    set +e
    elisa_run_timeout 10 "$shadow_rebind_good_output" >"$shadow_rebind_good_log.run" 2>&1
    run_status=$?
    set -e
    [[ "$run_status" -eq 0 ]] || {
        echo "destroyed view lifetime smoke: same-region generic rebind control returned $run_status at O$optimization, expected 0" >&2
        cat "$shadow_rebind_good_log.run" >&2
        exit 1
    }

    qualified_reset_output="$WORK/qualified-reset-owner-O$optimization"
    qualified_reset_log="$qualified_reset_output.log"
    if "$STAGE1" -emit llvm "-O$optimization" -o "$qualified_reset_output.ll" "$ARENA_QUALIFIED_RESET_BAD" >"$qualified_reset_log" 2>&1; then
        echo "destroyed view lifetime smoke: qualified reset wrapper failed to invalidate its exact module-owned Arena& at O$optimization" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "arena"' "$qualified_reset_log" || {
        echo "destroyed view lifetime smoke: qualified reset wrapper refusal lost the arena dependency at O$optimization" >&2
        cat "$qualified_reset_log" >&2
        exit 1
    }
    [[ ! -e "$qualified_reset_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a stale value after qualified reset at O$optimization" >&2; exit 1; }

    qualified_owner_collision_output="$WORK/qualified-owner-collision-live-O$optimization"
    qualified_owner_collision_log="$qualified_owner_collision_output.log"
    "$STAGE1" -emit exe "-O$optimization" -o "$qualified_owner_collision_output" "$ARENA_QUALIFIED_OWNER_COLLISION_GOOD" >"$qualified_owner_collision_log" 2>&1 || {
        echo "destroyed view lifetime smoke: a non-resetting qualified owner inherited another module's same-leaf reset summary at O$optimization" >&2
        cat "$qualified_owner_collision_log" >&2
        exit 1
    }
    set +e
    elisa_run_timeout 10 "$qualified_owner_collision_output" >"$qualified_owner_collision_log.run" 2>&1
    run_status=$?
    set -e
    [[ "$run_status" -eq 0 ]] || {
        echo "destroyed view lifetime smoke: qualified same-leaf non-reset control returned $run_status at O$optimization" >&2
        cat "$qualified_owner_collision_log.run" >&2
        exit 1
    }

    qualified_alias_owner_collision_output="$WORK/qualified-alias-owner-collision-O$optimization"
    qualified_alias_owner_collision_log="$qualified_alias_owner_collision_output.log"
    set +e
    "$STAGE1" -emit llvm "-O$optimization" -o "$qualified_alias_owner_collision_output.ll" "$ARENA_QUALIFIED_ALIAS_OWNER_COLLISION_BAD" >"$qualified_alias_owner_collision_log" 2>&1
    qualified_alias_status=$?
    set -e
    if [[ "$qualified_alias_status" -ne 1 ]]; then
        echo "destroyed view lifetime smoke: a module alias borrowed a same-spelled non-resetting owner's summary at O$optimization" >&2
        cat "$qualified_alias_owner_collision_log" >&2
        exit 1
    fi
    rg -Fq 'region dependency facts were invalidated by destroy of region "arena"' "$qualified_alias_owner_collision_log" || {
        echo "destroyed view lifetime smoke: module-alias reset refusal lost the arena dependency at O$optimization" >&2
        cat "$qualified_alias_owner_collision_log" >&2
        exit 1
    }
    [[ ! -e "$qualified_alias_owner_collision_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for a stale value after aliased reset at O$optimization" >&2; exit 1; }

    aggregate_escape_output="$WORK/region-tied-aggregate-escape-O$optimization"
    aggregate_escape_log="$aggregate_escape_output.log"
    set +e
    "$STAGE1" -emit llvm "-O$optimization" -o "$aggregate_escape_output.ll" "$ARENA_REGION_TIED_AGGREGATE_BAD" >"$aggregate_escape_log" 2>&1
    aggregate_escape_status=$?
    set -e
    if [[ "$aggregate_escape_status" -ne 1 ]]; then
        echo "destroyed view lifetime smoke: accepted a region-tied aggregate returned after freeing its local owner at O$optimization" >&2
        cat "$aggregate_escape_log" >&2
        exit 1
    fi
    rg -Fq 'value "payload" cannot be used: region dependency facts were invalidated by destroy of region "arena"' "$aggregate_escape_log" || {
        echo "destroyed view lifetime smoke: aggregate return refusal lost its region dependency at O$optimization" >&2
        cat "$aggregate_escape_log" >&2
        exit 1
    }
    [[ ! -e "$aggregate_escape_output.ll" ]] || { echo "destroyed view lifetime smoke: wrote LLVM for an aggregate escaping a freed owner at O$optimization" >&2; exit 1; }
done

echo "destroyed view lifetime smoke OK: stale uses are rejected; live, last-use, and shadowed-region controls pass at O0/O2"
