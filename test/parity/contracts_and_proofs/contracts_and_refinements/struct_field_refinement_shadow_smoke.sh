#!/usr/bin/env bash
# Unproven struct field refinements must block object emission. Loop/local shadows cannot inherit
# a same-named refined parameter's fact, while constants and refined parameters remain accepted.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
BAD="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/struct_field_refinement_shadowed_loop.elisa"
BAD_SHADOWED_PARAM="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/field_ref_shadowed_param.elisa"
BAD_STORE="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/struct_field_refinement_unproven_store.elisa"
BAD_COMPOUND="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/struct_field_refinement_unproven_compound_store.elisa"
BAD_REFINED="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/struct_field_refinement_mismatched_param.elisa"
BAD_UPDATE="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/struct_field_refinement_record_update.elisa"
BAD_STALE_ASSIGN="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/struct_field_refinement_stale_after_assign.elisa"
BAD_STALE_CALL="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/struct_field_refinement_stale_after_call.elisa"
BAD_ALIAS_WRITE="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/struct_field_refinement_stale_after_alias_write.elisa"
BAD_ZEROED="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed.elisa"
BAD_ZEROED_ALIAS="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_alias.elisa"
BAD_NESTED_ZEROED="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_nested_zeroed.elisa"
BAD_ZEROED_ASSIGNMENT="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_assignment.elisa"
BAD_ZEROED_GLOBAL="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_global.elisa"
BAD_ZEROED_CONDITIONAL="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_conditional.elisa"
BAD_ZEROED_NESTED_AGGREGATE="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_nested_aggregate.elisa"
BAD_ZEROED_MATCH="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_match.elisa"
BAD_ZEROED_CATCH="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_catch.elisa"
BAD_ZEROED_IDENTITY_CALL="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_identity_call.elisa"
BAD_ZEROED_NAMED_CALL="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_named_call.elisa"
BAD_ZEROED_GENERIC_CALL="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_generic_call.elisa"
BAD_ZEROED_GENERIC_CALL_LINE_ZERO="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_generic_call_line_zero.elisa"
GOOD_ZEROED_SHADOWED_FUNCTION_VALUE="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_shadowed_function_value.elisa"
BAD_ZEROED_RETURN="$ROOT/test/repro/contracts_and_refinements/zeroed_field_refinements/struct_field_refinement_zeroed_return.elisa"
GOOD="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/struct_field_refinement_refined_param.elisa"
GOOD_RETURN="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/struct_field_refinement_valid_return.elisa"
GOOD_RETURN_SCOPE="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/field_return_scope_shadow.pos.elisa"
BAD_RETURN_SCOPE_RESTORE="$ROOT/test/repro/contracts_and_refinements/field_refinement_scopes/field_return_scope_restore.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-field-refinement-shadow.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

"$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0"
"$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

# Matching input and field refinements remain valid on both stages, including a mutable-reference
# store through a parameter whose struct type is wrapped in `mutable` and `&`.
"$STAGE0" -emit obj -O0 -o "$WORK/good-stage0.o" "$GOOD" >"$WORK/good-stage0.log" 2>&1 || {
    cat "$WORK/good-stage0.log" >&2
    exit 1
}
ELISACORE_BIN="$STAGE0" ELISA_STAGE1_BIN="$STAGE1" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -O0 -o "$WORK/good-stage1.o" "$GOOD" >"$WORK/good-stage1.log" 2>&1 || {
        cat "$WORK/good-stage1.log" >&2
        exit 1
    }
"$STAGE0" -emit obj -O0 -o "$WORK/good-return-scope-stage0.o" "$GOOD_RETURN_SCOPE" >"$WORK/good-return-scope-stage0.log" 2>&1 || {
    cat "$WORK/good-return-scope-stage0.log" >&2
    exit 1
}
ELISACORE_BIN="$STAGE0" ELISA_STAGE1_BIN="$STAGE1" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -O0 -o "$WORK/good-return-scope-stage1.o" "$GOOD_RETURN_SCOPE" >"$WORK/good-return-scope-stage1.log" 2>&1 || {
        cat "$WORK/good-return-scope-stage1.log" >&2
        exit 1
    }
if grep -Fq 'refinement on the return of' "$WORK/good-return-scope-stage1.log"; then
    printf 'Stage1 reported a refinement-return failure for a Stage0-valid shadowed receiver\n' >&2
    cat "$WORK/good-return-scope-stage1.log" >&2
    exit 1
fi

ELISACORE_BIN="$STAGE0" ELISA_STAGE1_BIN="$STAGE1" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -O0 -o "$WORK/bad-return-scope-restore.o" "$BAD_RETURN_SCOPE_RESTORE" >"$WORK/bad-return-scope-restore.log" 2>&1 || {
        cat "$WORK/bad-return-scope-restore.log" >&2
        exit 1
    }
if [[ ! -e "$WORK/bad-return-scope-restore.o" ]] || ! grep -Fq 'refinement on the return of "restore_after_shadow_scope" could not be proven statically' "$WORK/bad-return-scope-restore.log"; then
    printf 'Stage1 did not restore and diagnose the unrefined by-value parameter after its shadow scope closed\n' >&2
    cat "$WORK/bad-return-scope-restore.log" >&2
    exit 1
fi

"$STAGE0" -emit obj -O0 -o "$WORK/good-return-stage0.o" "$GOOD_RETURN" >"$WORK/good-return-stage0.log" 2>&1 || {
    cat "$WORK/good-return-stage0.log" >&2
    exit 1
}
ELISACORE_BIN="$STAGE0" ELISA_STAGE1_BIN="$STAGE1" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -O0 -o "$WORK/good-return-stage1.o" "$GOOD_RETURN" >"$WORK/good-return-stage1.log" 2>&1 || {
        cat "$WORK/good-return-stage1.log" >&2
        exit 1
    }

reject_stage1() {
    local source="$1"
    local stem="$2"
    if ELISACORE_BIN="$STAGE0" ELISA_STAGE1_BIN="$STAGE1" \
        bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -O0 -o "$WORK/$stem.o" "$source" >"$WORK/$stem.log" 2>&1; then
        printf 'Stage1 emitted an object for an unproven struct field refinement: %s\n' "$source" >&2
        exit 1
    fi
    if [[ -e "$WORK/$stem.o" ]]; then
        printf 'Stage1 left an object behind after rejecting %s\n' "$source" >&2
        exit 1
    fi
    if ! grep -Fq 'where refinement on field "value" of Positive could not be proven statically' "$WORK/$stem.log"; then
        printf 'Stage1 rejected %s without the struct-field refinement diagnostic\n' "$source" >&2
        cat "$WORK/$stem.log" >&2
        exit 1
    fi
}

reject_stage1 "$BAD" "bad-construction"
reject_stage1 "$BAD_SHADOWED_PARAM" "bad-shadowed-refined-parameter"
reject_stage1 "$BAD_STORE" "bad-store"
reject_stage1 "$BAD_COMPOUND" "bad-compound-store"
reject_stage1 "$BAD_REFINED" "bad-mismatched-refinement"
reject_stage1 "$BAD_UPDATE" "bad-record-update"
reject_stage1 "$BAD_STALE_ASSIGN" "bad-stale-after-assign"
reject_stage1 "$BAD_STALE_CALL" "bad-stale-after-call"
reject_stage1 "$BAD_ALIAS_WRITE" "bad-stale-after-alias-write"
reject_stage1 "$BAD_ZEROED" "bad-zeroed"
reject_stage1 "$BAD_ZEROED_ALIAS" "bad-zeroed-alias"
reject_stage1 "$BAD_NESTED_ZEROED" "bad-nested-zeroed"
reject_stage1 "$BAD_ZEROED_ASSIGNMENT" "bad-zeroed-assignment"
reject_stage1 "$BAD_ZEROED_GLOBAL" "bad-zeroed-global"
reject_stage1 "$BAD_ZEROED_CONDITIONAL" "bad-zeroed-conditional"
reject_stage1 "$BAD_ZEROED_NESTED_AGGREGATE" "bad-zeroed-nested-aggregate"
reject_stage1 "$BAD_ZEROED_MATCH" "bad-zeroed-match"
reject_stage1 "$BAD_ZEROED_CATCH" "bad-zeroed-catch"
reject_stage1 "$BAD_ZEROED_IDENTITY_CALL" "bad-zeroed-identity-call"
reject_stage1 "$BAD_ZEROED_NAMED_CALL" "bad-zeroed-named-call"
reject_stage1 "$BAD_ZEROED_GENERIC_CALL" "bad-zeroed-generic-call"
reject_stage1 "$BAD_ZEROED_GENERIC_CALL_LINE_ZERO" "bad-zeroed-generic-call-line-zero"
reject_stage1 "$BAD_ZEROED_RETURN" "bad-zeroed-return"

ELISACORE_BIN="$STAGE0" ELISA_STAGE1_BIN="$STAGE1" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -O0 -o "$WORK/good-zeroed-shadowed-function-value.o" "$GOOD_ZEROED_SHADOWED_FUNCTION_VALUE" >"$WORK/good-zeroed-shadowed-function-value.log" 2>&1 || {
        printf 'Stage1 incorrectly used a same-named global function signature for a shadowing function value\n' >&2
        cat "$WORK/good-zeroed-shadowed-function-value.log" >&2
        exit 1
    }

echo "struct-field refinement shadow smoke OK: unproven constructions and stale facts are rejected; refined returns from block, assignment, loop, and match shadows remain accepted"
