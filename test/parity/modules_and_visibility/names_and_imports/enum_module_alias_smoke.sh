#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Module alias constructors and patterns must use the declaring enum's identity.
# A module's type alias of a const enum names its variants, bare or qualified, though
# another module declares an enum of the same name.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-enum-alias.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
compilers=("$STAGE1")
[[ ! -x "$STAGE0" ]] || compilers+=("$STAGE0")
for compiler in "${compilers[@]}"; do
    for level in 0 2; do
        for repro in enum_module_alias_payload enum_module_alias_reference enum_module_alias_nested enum_module_alias_chained enum_module_nested_direct enum_module_nested_deep enum_module_ancestor_relative enum_module_ancestor_nearest enum_module_ancestor_deep enum_module_ancestor_mixed_type enum_module_ancestor_canonical_alias enum_module_ancestor_const_values enum_module_ancestor_packed enum_module_alias_scoped_type_collision enum_module_type_alias_variants; do
            "$compiler" -emit obj "-O$level" -o "$WORK/valid.o" "$ROOT/test/repro/enums_and_constants/enum_module_aliases/accepted/$repro.elisa"
            "${ELISA_CLANG:-clang}" -fno-builtin -o "$WORK/valid" "$WORK/valid.o" "$RUNTIME" "$ROOT/scripts/pymodule_runtime_fallback.c" "$ROOT/test/parity/profile_hooks.c"
            set +e
            "$WORK/valid"
            status=$?
            set -e
            [[ "$status" == 42 ]] || { echo "$repro returned $status at O$level ($compiler)" >&2; exit 1; }
            "$compiler" -emit llvm "-O$level" -o "$WORK/valid.ll" "$ROOT/test/repro/enums_and_constants/enum_module_aliases/accepted/$repro.elisa"
            "${ELISA_OPT:-${ELISA_LLVM_OPT:-$ELISA_LLVM_BIN_DIR/opt}}" -passes=verify -disable-output "$WORK/valid.ll"
        done
        for negative in enum_module_alias_wrong_owner enum_module_nested_wrong_owner enum_module_alias_chained_wrong_owner enum_module_ancestor_wrong_owner enum_module_ancestor_const_wrong_owner enum_module_ancestor_const_wrong_width enum_module_ancestor_const_invalid_literal enum_module_ancestor_const_negative_literal enum_module_ancestor_const_invalid_cast enum_module_wrong_payload_pattern enum_module_wrong_payload_pattern_expr enum_module_wrong_nested_payload_pattern enum_module_wrong_payload_is_pattern; do
            for mode in llvm obj; do
                output="$WORK/wrong-owner.$mode"
                if "$compiler" -emit "$mode" "-O$level" -o "$output" "$ROOT/test/repro/enums_and_constants/enum_module_aliases/rejected/$negative.elisa" > "$WORK/wrong-owner.log" 2>&1; then
                    echo 'accepted enum from the wrong declaring module' >&2
                    exit 1
                fi
                [[ ! -e "$output" ]] || { echo 'wrong-owner rejection left an artifact' >&2; exit 1; }
                rg -q 'return type expects|match arm expects|nested match pattern expects enum|is expects a variant of enum|backend declined|backend could not produce a linkable unit' "$WORK/wrong-owner.log" || { cat "$WORK/wrong-owner.log" >&2; exit 1; }
            done
        done
    done
done
for level in 0 2; do
    "$STAGE1" -emit obj "-O$level" -o "$WORK/same-line.o" "$ROOT/test/repro/enums_and_constants/enum_module_aliases/accepted/enum_module_alias_same_line.elisa"
    "${ELISA_CLANG:-clang}" -fno-builtin -o "$WORK/same-line" "$WORK/same-line.o" "$RUNTIME" "$ROOT/scripts/pymodule_runtime_fallback.c" "$ROOT/test/parity/profile_hooks.c"
    set +e
    "$WORK/same-line"
    status=$?
    set -e
    [[ "$status" == 42 ]] || { echo "enum_module_alias_same_line returned $status at O$level ($STAGE1)" >&2; exit 1; }
    "$STAGE1" -emit llvm "-O$level" -o "$WORK/same-line.ll" "$ROOT/test/repro/enums_and_constants/enum_module_aliases/accepted/enum_module_alias_same_line.elisa"
    "${ELISA_OPT:-${ELISA_LLVM_OPT:-$ELISA_LLVM_BIN_DIR/opt}}" -passes=verify -disable-output "$WORK/same-line.ll"
    # Stage1 enforces the documented `::`-only module rule through chained aliases.
    # Stage0 currently misses this nested alias prefix, so keep this regression Stage1-only.
    for mode in llvm obj; do
        output="$WORK/chained-dot-type.$mode"
        if "$STAGE1" -emit "$mode" "-O$level" -o "$output" "$ROOT/test/repro/enums_and_constants/enum_module_aliases/rejected/enum_module_alias_chained_dot_type.elisa" > "$WORK/chained-dot-type.log" 2>&1; then
            echo "accepted dotted nested module path through an alias chain at O$level ($STAGE1)" >&2
            exit 1
        fi
        [[ ! -e "$output" ]] || { echo 'invalid chained module type path left an artifact' >&2; exit 1; }
        rg -q 'is a namespace; write' "$WORK/chained-dot-type.log" || { cat "$WORK/chained-dot-type.log" >&2; exit 1; }
    done
done
echo 'enum module alias smoke OK: declaration-specific payload tags, direct/alias construction, null variants, patterns, type-alias variant heads and live reference extraction at O0/O2'
