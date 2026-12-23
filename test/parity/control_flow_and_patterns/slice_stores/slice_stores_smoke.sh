#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `target[low:high] <- source` stores into the elements of a slice: a copy, the values of a
# comprehension or a list (docs/language/memory_and_ownership/slice-stores.md). Only Stage1 has
# the statement. The programs are in test/parity/fixtures/slice_stores, built at -O0 and -O2:
#   stored.elisa          every form, into every place that has elements
#   against_loops.elisa   random lengths, offsets and overlaps, compared with plain loops
#   amounts.elisa         compound stores of one value, computed once, for every element
#   zipped.elisa          several arrays at once, `first.zip(second)`, and stores of a value for each
#   lengths_differ.elisa  lengths that differ when the program runs stop it
#   refused_forms.elisa   what is refused before the types are known, with the message for each
#   refused.elisa         what is refused for its types, with the message for each
#   refused_zip_forms.elisa, refused_zips.elisa   the same two kinds for `zip`
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURES="$ROOT/test/parity/fixtures/slice_stores"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/slice-stores.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "slice stores smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$CLANG" && -f "$RUNTIME" ]] || fail "no clang or no runtime object to link the programs with"

# Builds SOURCE at OPTIMIZATION and runs it; the status is the program's.
run_program() {
    local source="$1" optimization="$2" built="$WORK/program"
    "$STAGE1" -emit obj "$optimization" -o "$built.o" "$source" >"$built.log" 2>&1 || {
        cat "$built.log" >&2
        fail "$(basename "$source") does not compile at $optimization"
    }
    # shellcheck disable=SC2086  # several flags, or none
    "$CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$built" "$built.o" "$RUNTIME" || fail "$(basename "$source") does not link at $optimization"
    "$built" >/dev/null 2>&1
}

for optimization in -O0 -O2; do
    for program in stored against_loops amounts zipped; do
        status=0
        run_program "$FIXTURES/$program.elisa" "$optimization" || status=$?
        [[ "$status" == 0 ]] || fail "$program at $optimization returned $status, not 0"
    done
    for form in 0 1 2 3 4 5 6 7 8 9; do
        sed "s/^const FORM: i64 = 0$/const FORM: i64 = $form/" "$FIXTURES/lengths_differ.elisa" >"$WORK/lengths_differ_$form.elisa"
        status=0
        { run_program "$WORK/lengths_differ_$form.elisa" "$optimization"; } 2>"$WORK/shell.log" || status=$?
        if [[ "$form" == 0 ]]; then
            [[ "$status" == 0 ]] || fail "a program that stores nothing returned $status at $optimization"
        else
            [[ "$status" -gt 128 ]] || fail "form $form at $optimization returned $status and was not stopped by its lengths"
        fi
    done
done
echo "  slice stores write what the loops they stand for write, and stop where the lengths differ"

for refused in refused_forms refused refused_zip_forms refused_zips; do
    status=0
    "$STAGE1" -emit check "$FIXTURES/$refused.elisa" >"$WORK/$refused.log" 2>&1 || status=$?
    [[ "$status" != 0 ]] || fail "$refused.elisa was accepted"
    grep -v 'warning:' "$WORK/$refused.log" | grep -o "$refused\.elisa:.*" | LC_ALL=C sort >"$WORK/$refused.errors" || true
    LC_ALL=C sort "$FIXTURES/$refused.expected" | cmp -s - "$WORK/$refused.errors" || {
        LC_ALL=C sort "$FIXTURES/$refused.expected" | diff - "$WORK/$refused.errors" >&2 || true
        fail "$refused.elisa is not refused in the expected words"
    }
done
echo "slice stores smoke OK"
