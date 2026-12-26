#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-effect-handler.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

# Run the same gate in bounded batches when a host caps individual test processes.
EFFECT_SMOKE_PHASE="${ELISA_EFFECT_SMOKE_PHASE-all}"
case "$EFFECT_SMOKE_PHASE" in
    all|compile|native|ir|diagnostics) ;;
    *) echo "unknown effect smoke phase: $EFFECT_SMOKE_PHASE" >&2; exit 2 ;;
esac
effect_smoke_phase() {
    [[ "$EFFECT_SMOKE_PHASE" == all || "$EFFECT_SMOKE_PHASE" == "$1" ]]
}

if [[ ! -x "$STAGE1" ]]; then
    echo "effect_handler_stage1_smoke FAIL: no stage1 seed at $STAGE1" >&2
    exit 1
fi
python3 "$ROOT/test/proofs/semantic_declarations/effects/check_effect_generic_owner_line_zero.py"
python3 "$ROOT/test/proofs/semantic_declarations/effects/check_effect_install_owner_identity.py"
python3 "$ROOT/test/proofs/semantic_declarations/effects/check_effect_target_identity.py"
python3 "$ROOT/test/proofs/semantic_declarations/effects/check_effect_operation_identity.py"
python3 "$ROOT/test/proofs/semantic_declarations/effects/check_effect_module_alias_identity.py"
python3 "$ROOT/test/proofs/semantic_declarations/effects/check_effect_install_annotation_index.py"

# The fixtures sit in topic folders below test/fixtures/effects, and no two share a file name.
# effect_fixture NAME prints the path of the one fixture called NAME.
EFFECT_FIXTURES="$ROOT/test/fixtures/effects"
effect_fixture() {
    local found
    found="$(find "$EFFECT_FIXTURES" -type f -name "$1")"
    if [[ -z "$found" || "$found" == *$'\n'* ]]; then
        echo "expected exactly one effect fixture named $1 below $EFFECT_FIXTURES" >&2
        return 1
    fi
    printf '%s\n' "$found"
}

run_positive() {
    local fixture="$1"
    local stem="$(basename "$fixture" .elisa)"
    "$ROOT/scripts/elisac_stage1.sh" \
        -emit obj \
        -target-triple wasm32-unknown-unknown \
        -o "$WORK/$stem.o" \
        "$(effect_fixture "$fixture")" \
        >"$WORK/$stem.log" 2>&1 || {
        echo "effect compilation failed for $fixture" >&2
        sed -n '1,80p' "$WORK/$stem.log" >&2
        return 1
    }
    [[ -s "$WORK/$stem.o" ]] || {
        echo "effect handler output is empty for $fixture" >&2
        exit 1
    }
}

run_zero_overhead_ir() {
    local fixture="$1"
    local stem="$(basename "$fixture" .elisa)"
    "$ROOT/scripts/elisac_stage1.sh" \
        -emit llvm \
        -target-triple wasm32-unknown-unknown \
        -o "$WORK/$stem.ll" \
        "$(effect_fixture "$fixture")" \
        >"$WORK/$stem-llvm.log" 2>&1 || {
        echo "effect LLVM compilation failed for $fixture" >&2
        sed -n '1,80p' "$WORK/$stem-llvm.log" >&2
        return 1
    }
    grep -Eq 'call( [^@]*)?@([A-Za-z0-9_]+\.)?__handler__' "$WORK/$stem.ll" || {
        echo "expected a direct hidden-handler call in LLVM for $fixture" >&2
        sed -n '1,120p' "$WORK/$stem.ll" >&2
        exit 1
    }
    if grep -Eiq 'effect(_|\.)?(handler|dispatch|install)|continuation|resume' "$WORK/$stem.ll"; then
        echo "found runtime effect machinery in zero-overhead LLVM for $fixture" >&2
        exit 1
    fi
}

run_negative() {
    local fixture="$1"
    local expected="$2"
    local stem="$(basename "$fixture" .elisa)"
    if "$ROOT/scripts/elisac_stage1.sh" \
        -emit obj \
        -target-triple wasm32-unknown-unknown \
        -o "$WORK/$stem.o" \
        "$(effect_fixture "$fixture")" \
        >"$WORK/$stem.log" 2>&1; then
        echo "expected effect diagnostic for $fixture" >&2
        exit 1
    fi
    grep -Fq "$expected" "$WORK/$stem.log" || {
        echo "missing expected diagnostic for $fixture: $expected" >&2
        sed -n '1,40p' "$WORK/$stem.log" >&2
        exit 1
    }
}

run_interpret_warning() {
    local fixture="$1"
    local expected="$2"
    local stem="$(basename "$fixture" .elisa)"
    "$ROOT/scripts/elisac_stage1.sh" -emit interpret \
        "$(effect_fixture "$fixture")" \
        >"$WORK/$stem.log" 2>&1 || {
        echo "interpret failed for $fixture" >&2
        sed -n '1,80p' "$WORK/$stem.log" >&2
        return 1
    }
    grep -Fq "$expected" "$WORK/$stem.log" || {
        echo "missing expected warning for $fixture: $expected" >&2
        sed -n '1,80p' "$WORK/$stem.log" >&2
        return 1
    }
}

# These fixtures return distinct values so a wrong handler/module or swapped capture
# can no longer pass merely because code generation succeeded.
run_native_result() {
    local fixture="$1" expected="$2"
    local stem="$(basename "$fixture" .elisa)"
    local clang="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
    if [[ ! -x "$clang" ]]; then
        echo "native effect check SKIP: clang unavailable for $fixture"
        return
    fi
    "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$WORK/$stem-native.o" \
        "$(effect_fixture "$fixture")" >"$WORK/$stem-native.log" 2>&1
    "$clang" "$WORK/$stem-native.o" -o "$WORK/$stem-native"
    local actual=0
    "$WORK/$stem-native" || actual=$?
    [[ "$actual" == "$expected" ]] || {
        echo "wrong effect result for $fixture: expected $expected, got $actual" >&2
        exit 1
    }
}

run_native_contract() {
    local fixture="$1"
    local stem="$(basename "$fixture" .elisa)"
    "$ROOT/scripts/elisac_stage1.sh" -emit exe -O0 -o "$WORK/$stem-contract" \
        "$(effect_fixture "$fixture")" >"$WORK/$stem-contract.log" 2>&1
    "$WORK/$stem-contract"
}

run_direct_equivalence() {
    local llvm_diff="${ELISA_LLVM_DIFF:-$ELISA_LLVM_BIN_DIR/llvm-diff}"
    # Off Homebrew, use the LLVM the harness was pointed at (silently skipped before).
    if [[ ! -x "$llvm_diff" && -z "${ELISA_LLVM_DIFF:-}" && -x "${ELISA_LLVM_BIN_DIR:-}/llvm-diff" ]]; then
        llvm_diff="$ELISA_LLVM_BIN_DIR/llvm-diff"
    fi
    local stem
    for stem in helper_equivalence helper_equivalence_manual helper_generic_equivalence helper_generic_equivalence_manual; do
        "$ROOT/scripts/elisac_stage1.sh" -O2 -emit llvm \
            -target-triple wasm32-unknown-unknown -o "$WORK/$stem.ll" \
            "$(effect_fixture "$stem.elisa")" >"$WORK/$stem.log" 2>&1 || {
            sed -n '1,80p' "$WORK/$stem.log" >&2
            return 1
        }
        grep -Eq '^define .*@calculate\(' "$WORK/$stem.ll" || {
            echo "missing runtime-input equivalence function in $stem" >&2
            return 1
        }
        "$ROOT/scripts/elisac_stage1.sh" -O2 -emit obj \
            -target-triple wasm32-unknown-unknown -o "$WORK/$stem-equivalence.o" \
            "$(effect_fixture "$stem.elisa")"
        if [[ "$(uname -s)" == Darwin ]]; then
            "$ROOT/scripts/elisac_stage1.sh" -O2 -emit obj \
                -o "$WORK/$stem-equivalence-native.o" \
                "$(effect_fixture "$stem.elisa")"
        fi
    done
    # Compare the entire public functions, including checked-arithmetic control
    # flow, with SSA-renaming-aware LLVM comparison. Both runtime inputs remain
    # unknown in calculate; a constant-return test would be a weaker guarantee.
    if [[ -x "$llvm_diff" ]]; then
        "$llvm_diff" "$WORK/helper_equivalence.ll" \
            "$WORK/helper_equivalence_manual.ll" calculate main
        "$llvm_diff" "$WORK/helper_generic_equivalence.ll" \
            "$WORK/helper_generic_equivalence_manual.ll" calculate main
    else
        echo "optimized LLVM comparison SKIP: llvm-diff unavailable (object comparison still runs)"
    fi
    cmp "$WORK/helper_equivalence-equivalence.o" \
        "$WORK/helper_equivalence_manual-equivalence.o"
    cmp "$WORK/helper_generic_equivalence-equivalence.o" \
        "$WORK/helper_generic_equivalence_manual-equivalence.o"
    # Mach-O objects for these fixtures carry no source-name metadata. Do not
    # demand byte equality on ELF, where a differing STT_FILE entry is harmless.
    if [[ "$(uname -s)" == Darwin ]]; then
        cmp "$WORK/helper_equivalence-equivalence-native.o" \
            "$WORK/helper_equivalence_manual-equivalence-native.o"
        cmp "$WORK/helper_generic_equivalence-equivalence-native.o" \
            "$WORK/helper_generic_equivalence_manual-equivalence-native.o"
    fi
}

if effect_smoke_phase compile; then
run_positive "static_handler_bare.elisa"
run_positive "grouped_permission_family_rows.elisa"
run_positive "qualified_cast.elisa"
run_negative "qualified_cast_sibling.neg.elisa" 'does not subsume'
run_positive "qualified_permission_using_alias.elisa"
run_negative "qualified_permission_late_alias_conflict.neg.elisa" 'conflicting alias: "CapabilityScope" already aliases module "Backend.Parent", cannot also alias "Backend.Alternate"'
late_permission_alias_log="$WORK/qualified_permission_late_alias_conflict.neg.log"
[[ $(grep -cF 'conflicting alias:' "$late_permission_alias_log") == 1 ]] \
    || { echo "late permission alias fixture emitted an extra alias conflict: $(cat "$late_permission_alias_log")" >&2; exit 1; }
if grep -Fq 'requires can[Backend::Parent::Cap.Read]' "$late_permission_alias_log"; then
    echo "late permission alias fixture lost the earlier grant's canonical Backend.Parent target: $(cat "$late_permission_alias_log")" >&2
    exit 1
fi
run_positive "static_handler_capture.elisa"
run_positive "static_handler_scope_named.elisa"
run_positive "static_handler_qualified.elisa"
run_positive "static_handler_qualified_generic.elisa"
run_positive "chained_module_alias_effect_identity.elisa"
run_positive "handler_default_capture.elisa"
run_positive "handler_tail_resume.elisa"
run_positive "handler_resume_tail.elisa"
run_positive "nested_handler_forwarding.elisa"
run_positive "nested_handler_capture_forwarding.elisa"
run_positive "nested_install_same_line_identity.elisa"
run_positive "nested_module_install.elisa"
run_positive "local_handler_forwarding.elisa"
run_positive "handler_same_leaf_effect_identity.elisa"
run_positive "operation_identity_same_leaf_signature.elisa"
run_positive "install_same_name_handler_identity.elisa"
run_positive "helper_distinct_owners.elisa"
run_positive "helper_nested_subset.elisa"
run_positive "unused_effect_helper.elisa"
run_positive "helper_view_store.elisa"
run_positive "module_local_handler_helper_cross_module.elisa"
run_positive "handler_private_capture_types.elisa"
run_positive "static_handler_via.elisa"
run_positive "static_handler_generic_explicit.elisa"
run_positive "handler_via_install.elisa"
run_positive "handler_via_bare_abstract.elisa"
run_positive "handler_target_via.elisa"
run_positive "effectful_helper.elisa"
run_positive "effectful_helper_capture.elisa"
run_positive "effectful_helper_module.elisa"
run_positive "effectful_helper_generic.elisa"
run_positive "effectful_helper_generic_capture.elisa"
run_positive "effectful_helper_generic_module.elisa"
run_positive "effectful_helper_two_handlers.elisa"
run_positive "effectful_helper_chain.elisa"
run_positive "effectful_helper_nested_module.elisa"
run_positive "effectful_helper_module_sibling.elisa"
run_positive "module_duplicate_handler_names.elisa"
run_positive "module_forward_handler.elisa"
run_positive "module_forward_duplicate_handler_names.elisa"
run_positive "helper_namespace.elisa"
run_positive "helper_nested_selection.elisa"
run_positive "helper_explicit_generic.elisa"
run_positive "helper_explicit_chain.elisa"
run_positive "helper_qualified_chain.elisa"
run_positive "helper_generic_handler_selection.elisa"
run_positive "helper_generic_phantom_effect.elisa"
run_positive "helper_generic_effect_inferred.elisa"
run_positive "helper_generic_effect_line_zero.elisa"
run_positive "helper_generic_const_enum_selection.elisa"
run_positive "helper_generic_equivalence.elisa"
run_positive "helper_generic_equivalence_manual.elisa"
run_positive "helper_defaults.elisa"
run_positive "helper_sibling_capture.elisa"
run_positive "helper_multiple_effects.elisa"
run_positive "helper_module_install.elisa"
run_positive "helper_nested_capture.elisa"
run_positive "helper_error_union_capture.elisa"
run_positive "helper_error_union_overload_capture.elisa"
run_positive "helper_inferred_try_binding.elisa"
run_positive "helper_mutual_recursive.elisa"
fi

if effect_smoke_phase native; then
run_native_contract "helper_mutual_recursive.elisa"
run_native_result "handler_reply.elisa" 42
run_native_result "helper_namespace.elisa" 22
run_native_result "helper_extensions.elisa" 42
run_native_contract "helper_clone_call_grants.elisa"
run_native_result "nested_install_same_line_identity.elisa" 42
run_native_result "nested_module_install.elisa" 42
run_native_result "local_handler_forwarding.elisa" 42
run_native_result "handler_same_leaf_effect_identity.elisa" 42
run_native_result "operation_identity_same_leaf_signature.elisa" 42
run_native_result "install_same_name_handler_identity.elisa" 42
run_native_result "helper_distinct_owners.elisa" 42
run_native_result "helper_nested_subset.elisa" 42
run_native_result "unused_effect_helper.elisa" 42
run_native_result "module_local_handler_helper_cross_module.elisa" 42
run_native_contract "handler_private_capture_types.elisa"
run_native_result "chained_module_alias_effect_identity.elisa" 42
run_native_result "helper_explicit_chain.elisa" 31
run_native_contract "install_keeps_module_sibling_calls.elisa"
run_native_contract "operation_in_the_block.elisa"
run_native_contract "handler_capture_keeps_region.elisa"
run_negative "handler_capture_resets_region.neg.elisa" 'region dependency facts were invalidated by destroy of region "owner"'
run_native_result "helper_qualified_chain.elisa" 47
run_native_result "helper_multiple_effects.elisa" 33
run_native_result "helper_nested_capture.elisa" 22
run_native_result "helper_block_assignment.elisa" 64
run_native_result "helper_error_union_capture.elisa" 42
run_native_result "helper_error_union_overload_capture.elisa" 42
run_native_result "helper_inferred_try_binding.elisa" 130
run_native_result "module_duplicate_handler_names.elisa" 1
run_native_result "module_forward_handler.elisa" 7
run_native_result "module_forward_duplicate_handler_names.elisa" 1
run_native_result "helper_generic_handler_selection.elisa" 17
run_native_result "helper_generic_phantom_effect.elisa" 34
run_native_result "helper_generic_effect_inferred.elisa" 42
run_native_result "helper_generic_effect_line_zero.elisa" 83
run_native_result "helper_generic_const_enum_selection.elisa" 34
run_native_result "helper_generic_equivalence.elisa" 17
run_native_result "helper_generic_equivalence_manual.elisa" 17
run_direct_equivalence
fi

if effect_smoke_phase compile; then
run_positive "handler_target_via_forward.elisa"
run_positive "via_grant_covers_both_rows.elisa"
run_positive "via_grant_bare_block.elisa"
run_positive "via_grant_bare_multi_rows.elisa"
fi

if effect_smoke_phase ir; then
run_zero_overhead_ir "static_handler_capture.elisa"
run_zero_overhead_ir "nested_install_same_line_identity.elisa"
run_zero_overhead_ir "nested_module_install.elisa"
run_zero_overhead_ir "local_handler_forwarding.elisa"
run_zero_overhead_ir "handler_same_leaf_effect_identity.elisa"
run_zero_overhead_ir "install_same_name_handler_identity.elisa"
run_zero_overhead_ir "helper_distinct_owners.elisa"
run_zero_overhead_ir "helper_nested_subset.elisa"
run_zero_overhead_ir "module_local_handler_helper_cross_module.elisa"
run_zero_overhead_ir "static_handler_scope_named.elisa"
run_zero_overhead_ir "static_handler_qualified.elisa"
run_zero_overhead_ir "chained_module_alias_effect_identity.elisa"
run_zero_overhead_ir "static_handler_qualified_generic.elisa"
run_zero_overhead_ir "handler_default_capture.elisa"
run_zero_overhead_ir "nested_handler_forwarding.elisa"
run_zero_overhead_ir "nested_handler_capture_forwarding.elisa"
run_zero_overhead_ir "static_handler_generic_explicit.elisa"
run_zero_overhead_ir "handler_via_install.elisa"
run_zero_overhead_ir "handler_via_bare_abstract.elisa"
run_zero_overhead_ir "handler_target_via.elisa"
run_zero_overhead_ir "effectful_helper.elisa"
run_zero_overhead_ir "effectful_helper_capture.elisa"
run_zero_overhead_ir "effectful_helper_module.elisa"
run_zero_overhead_ir "effectful_helper_generic.elisa"
run_zero_overhead_ir "effectful_helper_generic_capture.elisa"
run_zero_overhead_ir "effectful_helper_generic_module.elisa"
run_zero_overhead_ir "effectful_helper_two_handlers.elisa"
run_zero_overhead_ir "effectful_helper_chain.elisa"
run_zero_overhead_ir "effectful_helper_nested_module.elisa"
run_zero_overhead_ir "effectful_helper_module_sibling.elisa"
run_zero_overhead_ir "helper_extensions.elisa"
run_zero_overhead_ir "module_duplicate_handler_names.elisa"
run_zero_overhead_ir "module_forward_handler.elisa"
run_zero_overhead_ir "module_forward_duplicate_handler_names.elisa"
run_zero_overhead_ir "helper_namespace.elisa"
run_zero_overhead_ir "helper_nested_selection.elisa"
run_zero_overhead_ir "helper_explicit_generic.elisa"
run_zero_overhead_ir "helper_explicit_chain.elisa"
run_zero_overhead_ir "helper_qualified_chain.elisa"
run_zero_overhead_ir "helper_generic_handler_selection.elisa"
run_zero_overhead_ir "helper_generic_phantom_effect.elisa"
run_zero_overhead_ir "helper_generic_effect_inferred.elisa"
run_zero_overhead_ir "helper_generic_effect_line_zero.elisa"
run_zero_overhead_ir "helper_generic_const_enum_selection.elisa"
run_zero_overhead_ir "helper_defaults.elisa"
run_zero_overhead_ir "helper_sibling_capture.elisa"
run_zero_overhead_ir "helper_multiple_effects.elisa"
run_zero_overhead_ir "helper_module_install.elisa"
run_zero_overhead_ir "helper_nested_capture.elisa"
grep -Eq 'call i64 @B\.__effect__emit__Sink__14__src_[0-9]+__at_[0-9]+\(' "$WORK/helper_namespace.ll" || {
    echo "qualified helper selected the wrong module" >&2
    exit 1
}
# The helper of the other module has a copy for this handler too, which nothing calls.
if grep -Eq '^define .*@A\.__effect__emit__Sink' "$WORK/helper_namespace.ll"; then
    echo "a copy of a helper that nothing calls was generated" >&2
    exit 1
fi
grep -Eq 'call void @__effect__emit__Other__12__src_[0-9]+__at_[0-9]+\(' "$WORK/helper_nested_selection.ll" || {
    echo "nested helper selected the outer handler" >&2
    exit 1
}
grep -Eq 'call void @Util.leaf\(\)' "$WORK/helper_sibling_capture.ll" || {
    echo "ordinary module sibling received handler captures" >&2
    exit 1
}
grep -A4 'define internal i1 @__effect__ask__[^ ]*__bool(' "$WORK/helper_generic_handler_selection.ll" | grep -Eq 'call i1 @__handler__BoolAnswer__get\(' || {
    echo "generic bool operation selected the wrong handler" >&2
    exit 1
}
grep -A4 'define internal i64 @__effect__ask__[^ ]*__i64(' "$WORK/helper_generic_handler_selection.ll" | grep -Eq 'call i64 @__handler__IntAnswer__get\(' || {
    echo "generic i64 operation selected the wrong handler" >&2
    exit 1
}
if grep -Eq 'call .*@emit\(|call .*@ask\(' "$WORK/helper_generic_handler_selection.ll"; then
    echo "generic effect helper remained as an ordinary call" >&2
    exit 1
fi
run_zero_overhead_ir "handler_target_via_forward.elisa"

capture_stem="handler_capture_once"
"$ROOT/scripts/elisac_stage1.sh" \
    -emit llvm \
    -target-triple wasm32-unknown-unknown \
    -o "$WORK/$capture_stem.ll" \
    "$(effect_fixture "$capture_stem.elisa")" \
    >"$WORK/$capture_stem-llvm.log" 2>&1
[[ "$(grep -Ec 'call i64 @make_capture\(' "$WORK/$capture_stem.ll")" == "1" ]] || {
    echo "expected handler capture expression to be evaluated once" >&2
    sed -n '1,160p' "$WORK/$capture_stem.ll" >&2
    exit 1
}
[[ "$(grep -Ec 'call void @__handler__TickHandler__ping' "$WORK/$capture_stem.ll")" == "2" ]] || {
    echo "expected both operations to call the hidden handler directly" >&2
    sed -n '1,160p' "$WORK/$capture_stem.ll" >&2
    exit 1
}
if grep -Eiq 'effect(_|\.)?(handler|dispatch|install)|continuation|resume' "$WORK/$capture_stem.ll"; then
    echo "found runtime effect machinery in zero-overhead LLVM for $capture_stem.elisa" >&2
    exit 1
fi

default_capture_stem="handler_default_capture"
[[ "$(grep -Ec 'store i64 7' "$WORK/$default_capture_stem.ll")" == "1" ]] || {
    echo "expected an omitted handler capture default to be evaluated once" >&2
    sed -n '1,120p' "$WORK/$default_capture_stem.ll" >&2
    exit 1
}
[[ "$(grep -Ec 'call void @__handler__Sink__ping' "$WORK/$default_capture_stem.ll")" == "2" ]] || {
    echo "expected both operations to reuse the materialized default capture" >&2
    sed -n '1,120p' "$WORK/$default_capture_stem.ll" >&2
    exit 1
}
if grep -Eiq 'effect(_|\\.)?(handler|dispatch|install)|continuation|resume' "$WORK/$default_capture_stem.ll"; then
    echo "found runtime effect machinery in zero-overhead LLVM for $default_capture_stem.elisa" >&2
    exit 1
fi

fi

if effect_smoke_phase diagnostics; then
run_negative "mismatched_handler.neg.elisa" 'effect handler "Wrong" realizes "Other"'
run_negative "missing_operation.neg.elisa" 'effect "Tick" has no operation "pong"'
run_negative "unhandled_effect.neg.elisa" 'abstract effect operation Tick.ping requires an installed handler'
run_negative "handler_signature_mismatch.neg.elisa" 'handler "Bad" operation "ping" does not match the abstract operation signature'
run_negative "abstract_operation_value.neg.elisa" 'abstract effect operation Tick.ping cannot be used as a value'
run_negative "operation_identity_same_leaf_missing_call.neg.elisa" 'effect "Tick" has no operation "ping"'
run_negative "operation_identity_same_leaf_missing_value.neg.elisa" 'effect "Tick" has no operation "ping"'
run_negative "operation_identity_same_leaf_generic_arity.neg.elisa" 'abstract effect specialization Tick expects 1 type argument(s), got 2'
run_negative "operation_identity_ambiguous_bare.neg.elisa" 'abstract effect operation Tick.ping requires an installed handler'
run_negative "late_duplicate_bare_operation_identity.neg.elisa" 'abstract effect operation Tick.ping requires an installed handler'
run_negative "late_nested_effect_identity.neg.elisa" 'handler "H" operation "ping" does not match the abstract operation signature'
run_negative "helper_ambiguous_bare_operation_identity.neg.elisa" 'abstract effect operation Tick.ping requires an installed handler'
run_negative "handler_specialization_call_mismatch.neg.elisa" 'abstract effect operation Writer[sview].write does not match the active handler specialization'
run_negative "handler_qualified_namespace_mismatch.neg.elisa" 'abstract effect operation A::Tick.ping does not match the active handler specialization; runtime effect dispatch is unavailable in the zero-overhead effect subset'
# Both modules declare the same effect family AND the same operation, so nothing but
# declaration identity separates them. The assertion is deliberately the stable half of
# the message: stage1 rejects these, but with a worse message than stage0's
# `undefined identifier "A.Tick"` -- see docs/effect-system-fix-status.md.
# All three declare the same effect family AND the same operation in two places, so nothing
# but declaration identity separates them. Each was a silent wrong answer: the call compiled
# into a direct call to the other module's handler.
run_negative "handler_qualified_head_other_module.neg.elisa" 'abstract effect operation Tick.ping does not match the active handler specialization'
run_negative "handler_toplevel_head_other_module.neg.elisa" 'abstract effect operation Tick.ping does not match the active handler specialization'
run_negative "handler_dotted_head_other_module.neg.elisa" '"A" is a namespace; write A::Tick'
# Effect ROWS use `.` for a concrete permission path, so a dotted row is only wrong when
# its leading segment names a module -- and then it must say so, like every other position.
run_negative "dotted_module_effect_install.neg.elisa" '"A" is a namespace; write A::Tick (`.` accesses value members, `::` accesses namespaces)'
run_negative "dotted_module_handler_target.neg.elisa" '"A" is a namespace; write A::Tick (`.` accesses value members, `::` accesses namespaces)'
run_negative "handler_specialization_arity.neg.elisa" 'handler "Sink" has invalid specialization of abstract effect "Writer": expected 1 type argument(s), got 2'
run_negative "operation_specialization_arity.neg.elisa" 'abstract effect specialization Writer expects 1 type argument(s), got 2'
run_negative "forward_partial_handler.neg.elisa" 'abstract effect operation Tick.ping requires an installed handler'
run_negative "unknown_abstract_operation_row.neg.elisa" 'effect "Tick" has no operation "pong"'
run_negative "unknown_abstract_operation_call.neg.elisa" 'effect "Tick" has no operation "pong"'
run_negative "operation_effect_row.neg.elisa" 'abstract effect row "Tick.ping" names operation "ping"; effect rows must name the family "Tick"'
run_negative "handler_operation_target_row.neg.elisa" 'abstract effect row "Tick.ping" names operation "ping"; effect rows must name the family "Tick"'
run_negative "via_operation_effect_row.neg.elisa" 'abstract effect row "Tick.ping via Console.Write" names operation "ping"; effect rows must name the family "Tick"'
run_negative "duplicate_abstract_operation.neg.elisa" 'effect "Tick" declares operation "ping" more than once'
run_negative "duplicate_handler_operation.neg.elisa" 'effect handler "Bad" declares operation "ping" more than once'
run_negative "via_unknown_abstract.neg.elisa" 'abstract effect family "Missing" is not declared'
run_negative "via_unknown_permission.neg.elisa" 'unknown permission "NoSuch"'
run_negative "handler_target_via_unknown_permission.neg.elisa" 'unknown permission "NoSuch"'
run_negative "permission_member_mismatch.neg.elisa" 'permission "LocalConsole" has no member "Read"'
run_negative "handler_implementation_access.neg.elisa" 'compiler-generated static effect operation "__handler__H__ping" is private'
run_negative "handler_capture_arity.neg.elisa" 'effect handler "Sink" requires 1 capture argument(s), got 0'
run_negative "nested_install_same_line_capture_count.neg.elisa" 'effect handler "Add" requires 1 capture argument(s), got 0'
run_negative "handler_unresolved_effect_target_identity.neg.elisa" 'unknown interface "Tick"'
run_negative "install_handler_outside_module.neg.elisa" 'undefined identifier "H"'
run_negative "handler_nested_resume.neg.elisa" 'handler "Bad" operation "ping" is outside the zero-overhead resumable subset'
run_negative "handler_reply_twice.neg.elisa" 'handler "Answer" operation "get" is outside the zero-overhead resumable subset'
run_negative "handler_reply_type.neg.elisa" 'return type expects i64, got bool'
run_negative "handler_resume_non_tail.neg.elisa" 'handler "Bad" operation "ping" is outside the zero-overhead resumable subset'
run_negative "handler_resume_nonvoid.neg.elisa" 'handler "Bad" operation "ping" is outside the zero-overhead resumable subset'
run_negative "effectful_helper_unhandled.neg.elisa" 'effectful helper "emit_tick" requires an installed handler for abstract effect "Tick"'
run_negative "unused_effect_helper.neg.elisa" 'effectful helper "twice" requires an installed handler for abstract effect "Reading"'
run_negative "helper_view_store.neg.elisa" 'store into longer-lived storage through argument 1'
run_negative "helper_distinct_owners.neg.elisa" 'effectful helper "sample" requires an installed handler for abstract effect "Reading"'
run_negative "local_handler_scope.neg.elisa" 'effectful helper "evaluate" requires an installed handler for abstract effect "Feedback"'
run_negative "helper_mixed_unhandled.neg.elisa" 'effectful helper "emit_tick" requires an installed handler for abstract effect "Tick"'
run_interpret_warning "deep_permission_alias_uncovered.warn.elisa" 'requires can[Local] and has no explicit local effect grant; add can Local.Read'
run_negative "helper_generic_specialization_mismatch.neg.elisa" 'abstract effect specialization mismatch'
run_negative "helper_clone_private.neg.elisa" 'is private'
run_positive "global_authority_same_target_aliases.elisa"
run_positive "global_authority_nested_alias_scope.elisa"
run_negative "global_authority_static_branch_alias_conflict.elisa" 'conflicting alias: "Shared" already aliases module "RootTarget", cannot also alias "NestedTarget"'
static_alias_log="$WORK/global_authority_static_branch_alias_conflict.log"
[[ $(grep -cF 'conflicting alias:' "$static_alias_log") == 1 ]] \
    || { echo "static-branch alias fixture emitted an extra alias conflict: $(cat "$static_alias_log")" >&2; exit 1; }
if grep -Fq 'requires can[RootTarget::slot.Read]' "$static_alias_log"; then
    echo "static-branch alias fixture resolved Shared to the wrong permission target: $(cat "$static_alias_log")" >&2
    exit 1
fi
run_positive "global_authority_active_static_alias.elisa"
run_positive "global_authority_nested_qualified_path.elisa"
fi

if [[ "$EFFECT_SMOKE_PHASE" == all ]]; then
    echo "effect handler stage1 smoke OK: handled effects, captures, nesting, resume, via permissions, and diagnostics are stable"
else
    echo "effect handler stage1 smoke phase $EFFECT_SMOKE_PHASE OK"
fi
