#!/usr/bin/env bash
# Run the Lean transition oracle against both compilers without writing
# generated fixtures or Lean build products into the checkout.
set -euo pipefail
cd "$(dirname "$0")"
root="$(cd ../.. && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
lean -o "$work/Resumption.olean" Resumption.lean
lean ResumableFrames.lean
export LEAN_PATH="$work${LEAN_PATH:+:$LEAN_PATH}"
{
    printf 'include "%s/elisacore_std/resumption.elisa"\n' "$root"
    cat resumption_checks.elisa
    echo
    lean --run ResumptionCases.lean
} > "$work/check.elisa"
# Keep the large-depth stress test separate from the small stack-storage control.
sed -e "1c\\
include \"$root/elisacore_std/resumption.elisa\"
" -e 's/4096/64/g' recursive_suspension.elisa > "$work/bounded.elisa"
stage0="${ELISACORE_BIN:-$HOME/.elisac/elisac-stage0}"
# Scoped iteration includes the full standard library. Stage0 emits the
# runtime in the object itself, so link only the native hooks in that case.
bash "$root/scripts/write_profiler_hook_fallbacks.sh" --host-callbacks > "$work/hooks.c"
"${ELISA_CLANG:-clang}" -fno-builtin -c "$work/hooks.c" -o "$work/hooks.o"
for compiler in "$stage0" "${ELISA_STAGE1_BIN:-$root/bin/elisac-stage1}"; do
    if "$compiler" -emit obj -o "$work/invalid.o" suspension_transfer.neg.elisa > "$work/error" 2>&1; then
        echo "accepted a local suspension across a thread boundary" >&2
        exit 1
    fi
    for direction in 'argument to' 'result of'; do
        grep -Fq "$direction "'"task" is not structurally shareable across threads' "$work/error" || { cat "$work/error" >&2; exit 1; }
    done
    if "$compiler" -emit obj -o "$work/invalid.o" suspension_reuse.neg.elisa > "$work/error" 2>&1; then
        echo "accepted resume after cancellation" >&2
        exit 1
    fi
    grep -Fq '"held" cannot be used' "$work/error" || { cat "$work/error" >&2; exit 1; }
    if "$compiler" -emit obj -o "$work/invalid.o" suspension_unconsumed.neg.elisa > "$work/error" 2>&1; then
        echo "accepted unconsumed suspension" >&2
        exit 1
    fi
    grep -Fq 'linear value "held" must be consumed' "$work/error" || { cat "$work/error" >&2; exit 1; }
    if "$compiler" -emit obj -o "$work/invalid.o" suspension_discard.neg.elisa > "$work/error" 2>&1; then
        echo "accepted explicit suspension discard" >&2
        exit 1
    fi
    grep -Fq 'cannot discard a linear value with private fields outside module "Resumption"' "$work/error" ||
        { cat "$work/error" >&2; exit 1; }
    if "$compiler" -emit obj -o "$work/invalid.o" inferred_linear.neg.elisa > "$work/error" 2>&1; then
        echo "lost ownership of inferred linear results" >&2
        exit 1
    fi
    grep -Fq '"first" cannot be used' "$work/error" &&
        grep -Fq '"second" must be consumed' "$work/error" || { cat "$work/error" >&2; exit 1; }
    if "$compiler" -emit obj -o "$work/invalid.o" callback_owner.neg.elisa > "$work/error" 2>&1; then
        echo "lost ownership of a callback result" >&2
        exit 1
    fi
    grep -Fq 'linear value "pending" must be consumed' "$work/error" || { cat "$work/error" >&2; exit 1; }
    if "$compiler" -emit obj -o "$work/invalid.o" readonly_storage.neg.elisa > "$work/error" 2>&1; then
        echo "accepted read-only storage for a writable buffer" >&2
        exit 1
    fi
    [[ $(grep -c 'mutable view' "$work/error") == 2 ]] || { cat "$work/error" >&2; exit 1; }
    if "$compiler" -emit obj -o "$work/invalid.o" readonly_cursor_field.neg.elisa > "$work/error" 2>&1; then
        echo "accepted a read-only field as a mutable reference" >&2
        exit 1
    fi
    grep -Fq 'expects mutable Trace&' "$work/error" || { cat "$work/error" >&2; exit 1; }
    for invalid in callback_signature.neg.elisa suspension_reply.neg.elisa suspension_context.neg.elisa; do
        if "$compiler" -emit obj -o "$work/invalid.o" "$invalid" > "$work/error" 2>&1; then
            echo "accepted incompatible callback in $invalid" >&2
            exit 1
        fi
        grep -Eq 'argument [12] to .* expects fn|callback signature does not match|@resumable requires Suspension' "$work/error" ||
            { cat "$work/error" >&2; exit 1; }
    done
    for source in "$work/bounded.elisa" exchange.elisa; do
        "$compiler" -O3 -emit llvm -o "$work/control.ll" "$source"
        if grep -Eq '(call|invoke).*@(malloc|calloc|realloc|aligned_alloc)\(' "$work/control.ll"; then
            echo "unexpected heap allocation in $source" >&2
            exit 1
        fi
    done
    support="${ELISA_RUNTIME_OBJ:-$root/build/runtime/elisacore_runtime.o}"
    if [[ "$compiler" == "$stage0" ]]; then
        support="$work/hooks.o"
    fi
    for source in ../repro/collections/sequence_protocols/scoped_iteration.elisa parked_suspension.elisa cooperative_race.elisa; do
        for level in -O0 -O1 -O2 -O3; do
            "$compiler" "$level" -emit obj -o "$work/scoped.o" "$source"
            "${ELISA_CLANG:-clang}" "$work/scoped.o" "$support" -o "$work/scoped"
            "$work/scoped"
        done
    done
    for source in "$work/check.elisa" suspension.elisa generated_suspension.elisa nested_suspension.elisa recursive_suspension.elisa exchange.elisa zero_argument_overload.elisa; do
        for level in -O0 -O1 -O2 -O3; do
            "$compiler" "$level" -emit obj -o "$work/check.o" "$source"
            "${ELISA_CLANG:-clang}" "$work/check.o" "${ELISA_RUNTIME_OBJ:-$root/build/runtime/elisacore_runtime.o}" -o "$work/check"
            "$work/check"
        done
    done
done
