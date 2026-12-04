#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Zeroed values read through module aliases (docs/language/types_and_control_flow/module-aliases.md). An alias
# is visible in the module that declares it and in the modules inside it, the nearest one of
# a name hides those further out, and its target is read from the module that declares it.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
STAGE0="${ELISACORE_BIN:-${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}/compiler/bin/elisac}"
CLANG="${ELISA_CLANG:-clang}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-zeroed-alias.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
[[ -x "$STAGE1" ]] || { echo "zeroed module alias smoke: missing Stage1: $STAGE1" >&2; exit 2; }
if [[ -x "$STAGE0" ]]; then
    bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0"
fi
command -v "$CLANG" >/dev/null 2>&1 || { echo "zeroed module alias smoke: missing clang: $CLANG" >&2; exit 2; }

COMPILERS=("$STAGE1")
[[ -x "$STAGE0" ]] && COMPILERS+=("$STAGE0")

# An alias in a branch not taken, an alias declared again with the same target, an alias
# declared in another module and an alias hidden by a nearer one must not displace the
# alias a type path names, so these zeroed integers compile on both compilers, and the
# programs run and return 0.
for repro in zeroed_inactive_module_alias.elisa zeroed_nested_alias_precedence.elisa; do
    for compiler in "${COMPILERS[@]}"; do
        for level in 0 2; do
            output="$WORK/$(basename -- "$compiler")-${repro%.elisa}-O$level.ll"
            log="$output.log"
            if ! "$compiler" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/nested_module_aliases/$repro" >"$log" 2>&1; then
                echo "zeroed module alias smoke: $compiler rejected the selected module alias in $repro at -O$level" >&2
                cat "$log" >&2
                exit 1
            fi
            [[ -s "$output" ]] || {
                echo "zeroed module alias smoke: $compiler did not emit LLVM for $repro" >&2
                cat "$log" >&2
                exit 1
            }
        done
    done
    program="$WORK/stage1-${repro%.elisa}"
    "$STAGE1" -emit exe -o "$program" "$ROOT/test/repro/zeroed_initialization/nested_module_aliases/$repro" >"$program.log" 2>&1 || { cat "$program.log" >&2; echo "zeroed module alias smoke: Stage1 could not build $repro" >&2; exit 1; }
    "$program" || { echo "zeroed module alias smoke: Stage1's $repro did not return 0" >&2; exit 1; }
    if [[ -x "$STAGE0" ]]; then
        program="$WORK/stage0-${repro%.elisa}"
        "$STAGE0" -emit obj -o "$program.o" "$ROOT/test/repro/zeroed_initialization/nested_module_aliases/$repro" >"$program.log" 2>&1 || { cat "$program.log" >&2; echo "zeroed module alias smoke: Stage0 could not build $repro" >&2; exit 1; }
        "$CLANG" -o "$program" "$program.o" -lpthread || { echo "zeroed module alias smoke: Stage0's $repro does not link" >&2; exit 1; }
        "$program" || { echo "zeroed module alias smoke: Stage0's $repro did not return 0" >&2; exit 1; }
    fi
done

# An undecided branch alias beside an active one in the same module, before or after it,
# and an undecided alias in a nearer module may make the value an `sview`; an undecided
# alias inside a module is not visible at the top of the file. Stage1 reports three values.
for level in 0 2; do
    output="$WORK/stage1-zeroed-possible-module-alias-order-O$level.ll"
    log="$output.log"
    if "$STAGE1" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/nested_module_aliases/zeroed_possible_module_alias_order.elisa" >"$log" 2>&1; then
        echo "zeroed module alias smoke: Stage1 accepted an earlier possible alias that may select sview at -O$level" >&2
        exit 1
    fi
    [[ ! -e "$output" ]] || {
        echo "zeroed module alias smoke: failed possible-alias compilation left an LLVM artifact" >&2
        exit 1
    }
    invalid_zeroed_count="$(grep -Eci '(sview.*zeroed|zeroed.*sview)' "$log" || true)"
    [[ "$invalid_zeroed_count" == "3" ]] || {
        echo "zeroed module alias smoke: expected three invalid possible-alias sview diagnostics, got $invalid_zeroed_count" >&2
        cat "$log" >&2
        exit 1
    }
done

# A possible alias can target a nested module through an earlier alias head. Read inside
# the module that declares it, its nested sview type must remain visible to the zeroed
# safety check.
for level in 0 2; do
    output="$WORK/stage1-zeroed-possible-alias-head-chain-O$level.ll"
    log="$output.log"
    if "$STAGE1" -emit llvm "-O$level" -o "$output" "$ROOT/test/repro/zeroed_initialization/nested_module_aliases/zeroed_possible_alias_head_chain.elisa" >"$log" 2>&1; then
        echo "zeroed module alias smoke: Stage1 accepted a possible chained alias to sview at -O$level" >&2
        exit 1
    fi
    [[ ! -e "$output" ]] || {
        echo "zeroed module alias smoke: failed chained-alias compilation left an LLVM artifact" >&2
        exit 1
    }
    invalid_zeroed_count="$(grep -Eci '(sview.*zeroed|zeroed.*sview)' "$log" || true)"
    [[ "$invalid_zeroed_count" == "1" ]] || {
        echo "zeroed module alias smoke: expected one invalid chained-alias sview diagnostic, got $invalid_zeroed_count" >&2
        cat "$log" >&2
        exit 1
    }
done

echo "zeroed module alias smoke OK"
