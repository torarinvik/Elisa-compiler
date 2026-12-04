#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Non-null references must never be materialized from a zero bit pattern.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
python3 "$ROOT/test/proofs/semantic_declarations/generic_owner_identity/check_zeroed_generic_owner_identity.py"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
STAGE0="${ELISACORE_BIN:-${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}/compiler/bin/elisac}"
CLANG="${ELISA_CLANG:-clang}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-zeroed-ref.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
[[ -x "$STAGE1" ]] || { echo "zeroed reference smoke: missing Stage1: $STAGE1" >&2; exit 2; }
if [[ -x "$STAGE0" ]]; then
    bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0"
fi
command -v "$CLANG" >/dev/null 2>&1 || { echo "zeroed reference smoke: missing clang: $CLANG" >&2; exit 2; }

COMPILERS=("$STAGE1")
[[ -x "$STAGE0" ]] && COMPILERS+=("$STAGE0")
zeroed_case() { find "$ROOT/test/repro/zeroed_initialization" -name "$1" -type f; }  # a case's path, from its file name

for repro in \
    zeroed_nonnull_reference.elisa \
    zeroed_nonnull_reference_alias.elisa \
    zeroed_nonnull_reference_global.elisa \
    zeroed_nonnull_reference_return.elisa \
    zeroed_cstr_call_argument.elisa \
    zeroed_cstr_out_argument_then_read.elisa \
    zeroed_cstr_read_before_assignment.elisa \
    zeroed_cstr_assignment_one_branch.elisa \
    zeroed_cstr_reset_to_zeroed_before_read.elisa \
    zeroed_cstr_shadow_assignment_does_not_initialize_outer.elisa \
    zeroed_cstr_match_one_arm_write.elisa \
    zeroed_cstr_match_guarded_catchall_write.elisa \
    zeroed_generic_reference_return.elisa \
    zeroed_sview_return.elisa \
    zeroed_sview_field.elisa \
    zeroed_sview_trusted_field.elisa \
    zeroed_nested_global_module_alias.elisa \
    uninitialized_nonnull_reference.elisa \
    zeroed_nonnull_reference_field.elisa \
    zeroed_nonnull_reference_array_field.elisa \
    zeroed_nonnull_reference_tuple.elisa \
    zeroed_nonnull_reference_nested_field.elisa \
    zeroed_nonnull_reference_generic_field.elisa \
    zeroed_nonnull_reference_generic_field_line0.elisa \
    zeroed_generic_owner_collision_line_zero.elisa; do
    for compiler in "${COMPILERS[@]}"; do
        for level in 0 2; do
            output="$WORK/$(basename -- "$compiler")-${repro%.elisa}-O$level.ll"
            log="$WORK/$(basename -- "$compiler")-${repro%.elisa}-O$level.log"
            if "$compiler" -emit llvm "-O$level" -o "$output" "$(zeroed_case "$repro")" >"$log" 2>&1; then
                echo "zeroed reference smoke: $compiler accepted $repro at -O$level" >&2
                exit 1
            fi
            [[ ! -e "$output" ]] || {
                echo "zeroed reference smoke: failed compilation left an LLVM artifact for $repro" >&2
                exit 1
            }
            rg -q '(cannot initialize non-null reference .* from (zeroed|an omitted initializer)|cannot initialize aggregate .* from (zeroed|an omitted initializer): field .* requires a valid non-null value|cannot initialize .* from `zeroed`: .*non-null reference|use of uninitialized variable|(sview.*zeroed|zeroed.*sview))' "$log" || {
                echo "zeroed reference smoke: $compiler rejected $repro without the invalid-reference-initialization diagnostic" >&2
                cat "$log" >&2
                exit 1
            }
        done
    done
done

# A generic function whose declaration is mapped to logical line zero must still
# be recognized by its source offset when checking an unresolved `T = zeroed` value.
for level in 0 2; do
    output="$WORK/stage1-zeroed-generic-function-line-zero-O$level.ll"
    log="$output.log"
    if "$STAGE1" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/nominal_and_generic_identity/zeroed_generic_function_line_zero.elisa" >"$log" 2>&1; then
        echo "zeroed reference smoke: Stage1 accepted a zeroed generic value at logical line 0 at -O$level" >&2
        exit 1
    fi
    [[ ! -e "$output" ]] || {
        echo "zeroed reference smoke: failed line-zero generic compilation left an LLVM artifact" >&2
        exit 1
    }
    rg -q 'cannot initialize aggregate .* from zeroed: field .* requires a valid non-null value' "$log" || {
        echo "zeroed reference smoke: Stage1 rejected the line-zero generic value without its aggregate diagnostic" >&2
        cat "$log" >&2
        exit 1
    }
done

# Proven-inactive rows and losing nested aliases must not displace the selected scalar
# target during qualified type resolution.
for repro in zeroed_inactive_module_alias.elisa zeroed_nested_alias_precedence.elisa; do
    for compiler in "${COMPILERS[@]}"; do
        for level in 0 2; do
            output="$WORK/$(basename -- "$compiler")-${repro%.elisa}-O$level.ll"
            log="$output.log"
            if ! "$compiler" -emit llvm "-O$level" -o "$output" "$(zeroed_case "$repro")" >"$log" 2>&1; then
                echo "zeroed reference smoke: $compiler rejected the selected module alias in $repro at -O$level" >&2
                cat "$log" >&2
                exit 1
            fi
            [[ -s "$output" ]] || {
                echo "zeroed reference smoke: $compiler did not emit LLVM for $repro" >&2
                cat "$log" >&2
                exit 1
            }
        done
    done
done

# An earlier unresolved branch alias can change the selected `sview` target; a later
# unresolved same-scope alias and a nested possible alias behind a root direct alias cannot.
# The cross-scope branch/direct collision remains unknown, so Stage1 reports two invalid values.
for level in 0 2; do
    output="$WORK/stage1-zeroed-possible-module-alias-order-O$level.ll"
    log="$output.log"
    if "$STAGE1" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/nested_module_aliases/zeroed_possible_module_alias_order.elisa" >"$log" 2>&1; then
        echo "zeroed reference smoke: Stage1 accepted an earlier possible alias that may select sview at -O$level" >&2
        exit 1
    fi
    [[ ! -e "$output" ]] || {
        echo "zeroed reference smoke: failed possible-alias compilation left an LLVM artifact" >&2
        exit 1
    }
    invalid_zeroed_count="$(grep -Eci '(sview.*zeroed|zeroed.*sview)' "$log" || true)"
    [[ "$invalid_zeroed_count" == "2" ]] || {
        echo "zeroed reference smoke: expected two invalid possible-alias sview diagnostics, got $invalid_zeroed_count" >&2
        cat "$log" >&2
        exit 1
    }
done

# A possible alias can target a nested module through an earlier alias head. Its
# nested sview type must remain visible to the zeroed safety check.
for level in 0 2; do
    output="$WORK/stage1-zeroed-possible-alias-head-chain-O$level.ll"
    log="$output.log"
    if "$STAGE1" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/nested_module_aliases/zeroed_possible_alias_head_chain.elisa" >"$log" 2>&1; then
        echo "zeroed reference smoke: Stage1 accepted a possible chained alias to sview at -O$level" >&2
        exit 1
    fi
    [[ ! -e "$output" ]] || {
        echo "zeroed reference smoke: failed chained-alias compilation left an LLVM artifact" >&2
        exit 1
    }
    invalid_zeroed_count="$(grep -Eci '(sview.*zeroed|zeroed.*sview)' "$log" || true)"
    [[ "$invalid_zeroed_count" == "1" ]] || {
        echo "zeroed reference smoke: expected one invalid chained-alias sview diagnostic, got $invalid_zeroed_count" >&2
        cat "$log" >&2
        exit 1
    }
done

# Runtime inclusion must not suppress checks on invalid user values in the same unit.
# Integration once proposed disabling the entire pass when this flag was enabled.
for repro in zeroed_cstr_call_argument.elisa zeroed_nonnull_reference.elisa; do
    for level in 0 2; do
        output="$WORK/runtime-std-${repro%.elisa}-O$level.ll"
        log="$output.log"
        if ELISA_STAGE1_RUNTIME_STD=1 "$STAGE1" -emit llvm "-O$level" -o "$output" "$(zeroed_case "$repro")" >"$log" 2>&1; then
            echo "zeroed reference smoke: runtime inclusion suppressed $repro at -O$level" >&2
            exit 1
        fi
        [[ ! -e "$output" ]] || { echo "zeroed reference smoke: runtime inclusion left invalid LLVM output" >&2; exit 1; }
        rg -q 'use of uninitialized variable|cannot initialize non-null reference' "$log" || { cat "$log" >&2; exit 1; }
    done
done

# A borrowed view must not acquire a zero representation through a qualified alias.
# Both compiler generations resolve the qualified alias; guard the rejection in both.
for compiler in "${COMPILERS[@]}"; do
  for level in 0 2; do
    output="$WORK/$(basename -- "$compiler")-zeroed-qualified-sview-O$level.ll"
    log="$output.log"
    if "$compiler" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/qualified_aliases/zeroed_qualified_sview_alias.elisa" >"$log" 2>&1; then
        echo "zeroed reference smoke: $compiler accepted a module-qualified sview alias at -O$level" >&2
        exit 1
    fi
    [[ ! -e "$output" ]] || {
        echo "zeroed reference smoke: failed qualified-sview compilation left an LLVM artifact" >&2
        exit 1
    }
    rg -q 'sview with valid backing|`zeroed` cannot construct an `sview`' "$log" || {
        echo "zeroed reference smoke: qualified-sview rejection used the wrong diagnostic" >&2
        cat "$log" >&2
        exit 1
    }
  done
done

# A qualified handle alias is an invalid zero representation only when it is non-null.
# The non-null value must remain uninitialized until assigned; an optional handle's zero
# representation is valid and remains an accepted executable control.
for level in 0 2; do
    output="$WORK/stage1-zeroed-qualified-handle-O$level.ll"
    log="$WORK/stage1-zeroed-qualified-handle-O$level.log"
    if "$STAGE1" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/qualified_aliases/zeroed_qualified_handle_alias.elisa" >"$log" 2>&1; then
        echo "zeroed reference smoke: Stage1 accepted a returned module-qualified zeroed handle at -O$level" >&2
        exit 1
    fi
    [[ ! -e "$output" ]] || {
        echo "zeroed reference smoke: failed qualified-handle compilation left an LLVM artifact" >&2
        exit 1
    }
    rg -q 'use of uninitialized variable' "$log" || {
        echo "zeroed reference smoke: qualified-handle rejection used the wrong diagnostic" >&2
        cat "$log" >&2
        exit 1
    }
done

# Nested-module checks must resolve aliases against the file declaration tree while
# retaining the current module's narrower struct-field lookup context.
for level in 0 2; do
    for repro in zeroed_nested_module_sview_alias.elisa zeroed_nested_module_handle_alias.elisa zeroed_nested_module_reference_alias.elisa; do
        output="$WORK/stage1-$repro-O$level.ll"
        log="$WORK/stage1-$repro-O$level.log"
        if "$STAGE1" -emit llvm "-O$level" -o "$output" "$(zeroed_case "$repro")" >"$log" 2>&1; then
            echo "zeroed reference smoke: Stage1 accepted $repro at -O$level" >&2
            exit 1
        fi
        [[ ! -e "$output" ]] || {
            echo "zeroed reference smoke: failed nested-module compilation left an LLVM artifact for $repro" >&2
            exit 1
        }
        expected='sview with valid backing'
        if [[ "$repro" == zeroed_nested_module_handle_alias.elisa ]]; then
            expected='use of uninitialized variable'
        fi
        if [[ "$repro" == zeroed_nested_module_reference_alias.elisa ]]; then
            expected='cannot initialize non-null reference .* from zeroed'
        fi
        rg -q "$expected" "$log" || {
            echo "zeroed reference smoke: nested-module rejection used the wrong diagnostic for $repro" >&2
            cat "$log" >&2
            exit 1
        }
    done
done

# An `extend Module:` block is a second AST module fragment with the same owner. Its aliases
# share that module's namespace and can chain to aliases declared in the original fragment.
# This Stage1-only regression covers all three invalid-zero classifiers; the pinned Stage0
# currently reports these qualified aliases as unknown types.
for level in 0 2; do
    output="$WORK/stage1-zeroed-extended-module-alias-O$level.ll"
    log="$WORK/stage1-zeroed-extended-module-alias-O$level.log"
    if "$STAGE1" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/nested_module_aliases/zeroed_extended_module_alias_chain.elisa" >"$log" 2>&1; then
        echo "zeroed reference smoke: Stage1 accepted invalid aliases split across a module extension at -O$level" >&2
        exit 1
    fi
    [[ ! -e "$output" ]] || {
        echo "zeroed reference smoke: failed extended-module compilation left an LLVM artifact at -O$level" >&2
        exit 1
    }
    rg -q 'sview with valid backing' "$log" || {
        echo "zeroed reference smoke: extended-module sview alias used the wrong diagnostic" >&2
        cat "$log" >&2
        exit 1
    }
    rg -q 'variable "nested_view" expects sview with valid backing' "$log" || {
        echo "zeroed reference smoke: relative alias target was not resolved from its declaring module owner" >&2
        cat "$log" >&2
        exit 1
    }
    rg -q 'cannot initialize non-null reference .* from zeroed' "$log" || {
        echo "zeroed reference smoke: extended-module reference alias used the wrong diagnostic" >&2
        cat "$log" >&2
        exit 1
    }
    rg -q 'use of uninitialized variable' "$log" || {
        echo "zeroed reference smoke: extended-module handle alias used the wrong diagnostic" >&2
        cat "$log" >&2
        exit 1
    }
done

# Relative lookup must honor the closest module that defines the requested alias. A
# same-named outer alias must not make an inner scalar alias look like a borrowed view, and
# a nearer borrowed-view alias must not be skipped in favor of an enclosing scalar alias.
# The scalar shadow currently reaches a known Stage1 backend-decline path; accept either that
# conservative decline (without an sview safety diagnostic) or successful future lowering.
for level in 0 2; do
    output="$WORK/stage1-zeroed-nearest-scalar-O$level.ll"
    log="$WORK/stage1-zeroed-nearest-scalar-O$level.log"
    if ! "$STAGE1" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/relative_and_using_aliases/zeroed_relative_shadow_nearest_scalar.elisa" >"$log" 2>&1; then
        [[ ! -e "$output" ]] || {
            echo "zeroed reference smoke: backend decline left a nearest-scalar LLVM artifact at -O$level" >&2
            exit 1
        }
        if rg -q 'sview with valid backing' "$log"; then
            echo "zeroed reference smoke: outer borrowed-view alias shadowed the nearest scalar alias at -O$level" >&2
            cat "$log" >&2
            exit 1
        fi
        rg -q 'backend declined .*variable declaration' "$log" || {
            echo "zeroed reference smoke: nearest-scalar control failed outside the known backend-decline path" >&2
            cat "$log" >&2
            exit 1
        }
    fi

    output="$WORK/stage1-zeroed-nearest-sview-O$level.ll"
    log="$WORK/stage1-zeroed-nearest-sview-O$level.log"
    if "$STAGE1" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/relative_and_using_aliases/zeroed_relative_shadow_nearest_sview.elisa" >"$log" 2>&1; then
        echo "zeroed reference smoke: Stage1 skipped the nearest borrowed-view alias at -O$level" >&2
        exit 1
    fi
    [[ ! -e "$output" ]] || {
        echo "zeroed reference smoke: nearest-sview rejection left an LLVM artifact at -O$level" >&2
        exit 1
    }
    rg -q 'sview with valid backing' "$log" || {
        echo "zeroed reference smoke: nearest borrowed-view alias used the wrong diagnostic" >&2
        cat "$log" >&2
        exit 1
    }
done

# Module-qualified aliases must resolve by their complete declaration identity. Keep this
# Stage1-only check until Stage0's equivalent alias resolver is qualified as well.
for level in 0 2; do
    output="$WORK/stage1-zeroed-qualified-reference-O$level.ll"
    log="$WORK/stage1-zeroed-qualified-reference-O$level.log"
    if "$STAGE1" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/qualified_aliases/zeroed_qualified_nonnull_reference_alias.elisa" >"$log" 2>&1; then
        echo "zeroed reference smoke: Stage1 accepted a module-qualified non-null reference alias at -O$level" >&2
        exit 1
    fi
    [[ ! -e "$output" ]] || {
        echo "zeroed reference smoke: failed qualified-alias compilation left an LLVM artifact" >&2
        exit 1
    }
    rg -q 'cannot initialize non-null reference .* from zeroed' "$log" || {
        echo "zeroed reference smoke: qualified-alias rejection used the wrong diagnostic" >&2
        cat "$log" >&2
        exit 1
    }
done

# An unqualified alias imported lexically from an enclosing module keeps that declaration's
# owner for any qualified relative path in its target, even if the use site has a shadowing
# nested module with the same path.
for level in 0 2; do
    output="$WORK/stage1-zeroed-inherited-alias-owner-O$level.ll"
    log="$WORK/stage1-zeroed-inherited-alias-owner-O$level.log"
    if "$STAGE1" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/nested_module_aliases/zeroed_inherited_alias_owner_context.elisa" >"$log" 2>&1; then
        echo "zeroed reference smoke: Stage1 accepted an inherited sview alias with a shadowed relative target at -O$level" >&2
        exit 1
    fi
    [[ ! -e "$output" ]] || {
        echo "zeroed reference smoke: failed inherited-alias compilation left an LLVM artifact at -O$level" >&2
        exit 1
    }
    rg -q 'variable "inherited_view" expects sview with valid backing' "$log" || {
        echo "zeroed reference smoke: inherited alias target was not resolved from its declaration owner" >&2
        cat "$log" >&2
        exit 1
    }
done

# A module path may be written relative to the current module or any enclosing module.
# Exercise every classifier through those language-supported spellings; exact fully
# qualified paths are covered above. These checks stay Stage1-only until Stage0 implements
# the same declaration-owner lookup.
for level in 0 2; do
    for repro in \
        zeroed_relative_nested_module_sview_alias.elisa \
        zeroed_relative_sibling_module_sview_alias.elisa \
        zeroed_relative_nested_module_reference_alias.elisa \
        zeroed_relative_sibling_module_handle_alias.elisa; do
        output="$WORK/stage1-$repro-O$level.ll"
        log="$WORK/stage1-$repro-O$level.log"
        if "$STAGE1" -emit llvm "-O$level" -o "$output" "$(zeroed_case "$repro")" >"$log" 2>&1; then
            echo "zeroed reference smoke: Stage1 accepted relative module alias $repro at -O$level" >&2
            exit 1
        fi
        [[ ! -e "$output" ]] || {
            echo "zeroed reference smoke: failed relative-alias compilation left an LLVM artifact for $repro" >&2
            exit 1
        }
        expected='sview with valid backing'
        if [[ "$repro" == zeroed_relative_nested_module_reference_alias.elisa ]]; then
            expected='cannot initialize non-null reference .* from zeroed'
        elif [[ "$repro" == zeroed_relative_sibling_module_handle_alias.elisa ]]; then
            expected='use of uninitialized variable'
        fi
        rg -q "$expected" "$log" || {
            echo "zeroed reference smoke: relative-alias rejection used the wrong diagnostic for $repro" >&2
            cat "$log" >&2
            exit 1
        }
    done
done

# Nominal field sets must follow qualified owner identity, including generic heads.
for repro in zeroed_qualified_struct_identity.elisa zeroed_qualified_struct_reference_identity.elisa zeroed_qualified_generic_struct_identity.elisa zeroed_same_named_nested_structs.elisa; do
    for level in 0 2; do
        output="$WORK/${repro%.elisa}-O$level.ll"
        log="$WORK/${repro%.elisa}-O$level.log"
        if "$STAGE1" -emit llvm "-O$level" -o "$output" "$(zeroed_case "$repro")" >"$log" 2>&1; then
            echo "zeroed reference smoke: nominal identity accepted $repro at -O$level" >&2
            exit 1
        fi
        [[ ! -e "$output" ]] || { echo "zeroed reference smoke: rejected nominal identity left LLVM" >&2; exit 1; }
        expected='sview with valid backing'
        [[ "$repro" != zeroed_qualified_struct_reference_identity.elisa ]] || expected='cannot initialize aggregate .* from zeroed: field .* requires a valid non-null value'
        rg -q "$expected" "$log" || { cat "$log" >&2; exit 1; }
        if [[ "$repro" == zeroed_qualified_struct_identity.elisa ]]; then
            [[ $(rg -c 'sview with valid backing' "$log") -eq 2 ]] || { cat "$log" >&2; exit 1; }
        fi
    done
done

# Aggregate aliases must expose their resolved shape and declaration owner.
for repro in zeroed_qualified_tuple_alias.elisa zeroed_qualified_tuple_alias_owner.elisa; do
    for level in 0 2; do
        output="$WORK/${repro%.elisa}-O$level.ll"
        log="$WORK/${repro%.elisa}-O$level.log"
        if "$STAGE1" -emit llvm "-O$level" -o "$output" "$(zeroed_case "$repro")" >"$log" 2>&1; then
            echo "zeroed reference smoke: aggregate alias accepted $repro at -O$level" >&2
            exit 1
        fi
        [[ ! -e "$output" ]] || { echo "zeroed reference smoke: rejected aggregate alias left LLVM" >&2; exit 1; }
        rg -q 'sview.*zeroed|zeroed.*sview' "$log" || { cat "$log" >&2; exit 1; }
        if [[ "$repro" == zeroed_qualified_tuple_alias.elisa ]]; then
            rg -q 'cannot initialize aggregate .* from zeroed: field .* requires a valid non-null value' "$log" || { cat "$log" >&2; exit 1; }
            for invalid_name in pair views imported_pair; do
                rg -q "variable \"$invalid_name\".*sview.*zeroed|variable \"$invalid_name\".*zeroed.*sview" "$log" || { cat "$log" >&2; exit 1; }
            done
        fi
    done
done

# Module import aliases must retain the representation of the target type alias.
for repro in zeroed_using_module_alias.elisa zeroed_using_nested_module_alias.elisa zeroed_using_scoped_module_alias.elisa; do
    for level in 0 2; do
        output="$WORK/${repro%.elisa}-O$level.ll"
        log="$WORK/${repro%.elisa}-O$level.log"
        if "$STAGE1" -emit llvm "-O$level" -o "$output" "$(zeroed_case "$repro")" >"$log" 2>&1; then
            echo "zeroed reference smoke: module import alias accepted $repro at -O$level" >&2
            exit 1
        fi
        [[ ! -e "$output" ]] || { echo "zeroed reference smoke: rejected import alias left LLVM" >&2; exit 1; }
        rg -q 'sview.*zeroed|zeroed.*sview' "$log" || { cat "$log" >&2; exit 1; }
        if [[ "$repro" == zeroed_using_module_alias.elisa ]]; then
            rg -q 'cannot initialize non-null reference .* from zeroed' "$log" || { cat "$log" >&2; exit 1; }
            rg -q 'use of uninitialized variable' "$log" || { cat "$log" >&2; exit 1; }
        fi
    done
done

run_positive() {
    local compiler="$1" tag="$2" level="$3" source="$4"
    local name="$(basename -- "$source" .elisa)"
    local object="$WORK/$tag-$name-O$level.o" binary="$WORK/$tag-$name-O$level"
    "$compiler" -emit obj "-O$level" -o "$object" "$source"
    # Container controls exercise arena cleanup; link the same runtime as
    # real programs and discard runtime functions unused by this fixture.
    "$CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$binary" "$object" "${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
    set +e
    "$binary"
    local result=$?
    set -e
    [[ "$result" -eq 42 ]] || {
        echo "zeroed reference smoke: $tag at -O$level returned $result, expected 42" >&2
        exit 1
    }
}

for level in 0 2; do
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/cstr_initialization/zeroed_cstr_initialized_call_argument.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/cstr_initialization/zeroed_cstr_whole_assignment_call_argument.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/cstr_initialization/zeroed_cstr_both_branches_call_argument.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/cstr_initialization/zeroed_cstr_match_both_arms_call_argument.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/cstr_initialization/zeroed_cstr_match_returning_arm_call_argument.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/nonnull_references/valid_initialized_reference.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/nominal_and_generic_identity/zeroed_generic_scalar_field.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/nominal_and_generic_identity/zeroed_generic_phantom_scalar.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/nominal_and_generic_identity/zeroed_nested_generic_scalar.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/nonnull_references/zeroed_nullable_string_struct_array.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/nonnull_references/zeroed_nullable_reference_aggregate.elisa"
    if [[ -x "$STAGE0" ]]; then
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/cstr_initialization/zeroed_cstr_initialized_call_argument.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/cstr_initialization/zeroed_cstr_whole_assignment_call_argument.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/cstr_initialization/zeroed_cstr_both_branches_call_argument.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/cstr_initialization/zeroed_cstr_match_both_arms_call_argument.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/cstr_initialization/zeroed_cstr_match_returning_arm_call_argument.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/nonnull_references/valid_initialized_reference.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/nominal_and_generic_identity/zeroed_generic_scalar_field.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/nominal_and_generic_identity/zeroed_generic_phantom_scalar.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/nominal_and_generic_identity/zeroed_nested_generic_scalar.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/nonnull_references/zeroed_nullable_string_struct_array.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/nonnull_references/zeroed_nullable_reference_aggregate.elisa"
    fi
done

for level in 0 2; do
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/qualified_aliases/zeroed_qualified_nullable_reference_alias.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/qualified_aliases/zeroed_qualified_nullable_handle_alias.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/qualified_aliases/zeroed_qualified_nullable_sview_alias.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/nested_module_aliases/zeroed_nested_module_nullable_sview_alias.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/relative_and_using_aliases/zeroed_relative_nullable_sview_alias.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/relative_and_using_aliases/zeroed_using_nullable_module_alias.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/relative_and_using_aliases/zeroed_using_scalar_module_alias.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/qualified_aliases/zeroed_qualified_nullable_tuple_alias.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/qualified_aliases/zeroed_qualified_scalar_tuple_alias.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/qualified_aliases/zeroed_qualified_nested_nullable_tuple_alias.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/nominal_and_generic_identity/zeroed_qualified_struct_scalar_identity.elisa"
    run_positive "$STAGE1" stage1 "$level" "$ROOT/test/repro/zeroed_initialization/nominal_and_generic_identity/zeroed_qualified_generic_struct_scalar.elisa"
    if [[ -x "$STAGE0" ]]; then
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/qualified_aliases/zeroed_qualified_nullable_reference_alias.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/qualified_aliases/zeroed_qualified_nullable_handle_alias.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/qualified_aliases/zeroed_qualified_nullable_sview_alias.elisa"
        run_positive "$STAGE0" stage0 "$level" "$ROOT/test/repro/zeroed_initialization/nested_module_aliases/zeroed_nested_module_nullable_sview_alias.elisa"
    fi
done

# `zeroed` in a typed VALUE position (a call argument, or a conditional branch that
# initializes a binding or a return) receives the zero bit pattern directly: no later
# assignment can stage it. The same holds for a struct literal field and for the place a
# `<-` writes: a field, a rebindable local, or the referent of a reference parameter.
# Both compilers reject every representation that forbids zero, including through named,
# UFCS, qualified, nested, and generic calls.
for repro in \
    zeroed_value_reference_argument.elisa \
    zeroed_value_conditional_binding.elisa \
    zeroed_value_conditional_return.elisa \
    zeroed_value_named_argument.elisa \
    zeroed_value_extern_cstr_argument.elisa \
    zeroed_value_cstr_argument.elisa \
    zeroed_value_sview_argument.elisa \
    zeroed_value_ufcs_argument.elisa \
    zeroed_value_nested_call_argument.elisa \
    zeroed_value_explicit_generic_argument.elisa \
    zeroed_value_implicit_generic_argument.elisa \
    zeroed_value_qualified_call_argument.elisa \
    zeroed_value_aggregate_argument.elisa \
    zeroed_value_trusted_sview_argument.elisa \
    zeroed_value_reference_field_literal.elisa \
    zeroed_value_sview_field_literal.elisa \
    zeroed_value_generic_field_literal.elisa \
    zeroed_value_reference_field_assignment.elisa \
    zeroed_value_field_through_param_assignment.elisa \
    zeroed_value_nested_field_assignment.elisa \
    zeroed_value_qualified_field_assignment.elisa \
    zeroed_value_sview_local_assignment.elisa \
    zeroed_value_reference_rebind_assignment.elisa \
    zeroed_value_sview_write_through_assignment.elisa \
    zeroed_value_conditional_field_assignment.elisa \
    zeroed_value_array_element.elisa \
    zeroed_value_reference_array_element.elisa \
    zeroed_value_indexed_place_assignment.elisa \
    zeroed_value_reference_indexed_place_assignment.elisa \
    zeroed_value_inferred_generic_field_literal.elisa \
    zeroed_value_inferred_generic_reference_field_literal.elisa \
    zeroed_value_record_update_field.elisa \
    zeroed_value_record_update_reference_field.elisa \
    zeroed_value_function_value_argument.elisa \
    zeroed_value_function_param_argument.elisa \
    zeroed_value_using_alias_argument.elisa; do
    for compiler in "${COMPILERS[@]}"; do
        for level in 0 2; do
            output="$WORK/$(basename -- "$compiler")-${repro%.elisa}-O$level.ll"
            log="$output.log"
            if "$compiler" -emit llvm "-O$level" -o "$output" "$(zeroed_case "$repro")" >"$log" 2>&1; then
                echo "zeroed reference smoke: $compiler accepted $repro at -O$level" >&2
                exit 1
            fi
            [[ ! -e "$output" ]] || {
                echo "zeroed reference smoke: failed compilation left an LLVM artifact for $repro" >&2
                exit 1
            }
            rg -q 'cannot initialize .* from `zeroed`|`zeroed` cannot construct an `sview`' "$log" || {
                echo "zeroed reference smoke: $compiler rejected $repro without the zeroed value-position diagnostic" >&2
                cat "$log" >&2
                exit 1
            }
        done
    done
done

for level in 0 2; do
    for repro in \
        zeroed_value_optional_argument_ok.elisa \
        zeroed_value_shadowed_optional_ok.elisa \
        zeroed_value_extern_optional_ok.elisa \
        zeroed_value_scalar_ok.elisa \
        zeroed_value_trusted_reference_ok.elisa \
        zeroed_value_assignment_ok.elisa \
        zeroed_value_element_ok.elisa; do
        run_positive "$STAGE1" stage1 "$level" "$(zeroed_case "$repro")"
        if [[ -x "$STAGE0" ]]; then
            run_positive "$STAGE0" stage0 "$level" "$(zeroed_case "$repro")"
        fi
    done
done

echo "zeroed reference smoke OK: invalid non-null references reject across direct, aliased, aggregate, and generic storage; qualified non-null handles and borrowed views reject; zeroed call arguments, conditional values, struct literal fields, and assigned places reject; nullable references, handles, views, and reference-bearing aggregates return 42 at -O0/-O2"
