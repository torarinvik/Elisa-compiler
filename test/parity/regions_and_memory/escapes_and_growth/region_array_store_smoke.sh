#!/usr/bin/env bash
# REGION ARRAY STORES: an array allocated in a function body's region, stored in storage that
# outlives it, and an array built for storage no region is known for.
#
#   state: mutable State& = context.cast[mutable State&]
#   state.sites <- [1, 2, 3]       # no region to allocate in
#   state.sites.push(4)            # no region to grow into
#   state.sites <- local_array     # the array is freed with the body
#   param.rows[0] <- local_array   # so is the array in the parameter's element
#   keep(hold, sent)               # keep stores the caller's local `sent` in `hold`
#
# The checks are in src/semantic/regions/automatic_regions/region_array_stores.
#
#   1. every test/repro/borrow_and_escape_suites/region_array_store/rejected/*.elisa is
#      rejected by both compilers with the same error lines;
#   2. every accepted/*.elisa is accepted by both, each writing a non-empty object;
#   3. self_containing_struct.elisa is reported by both: the search for arrays inside a returned
#      struct must end in a struct that contains itself;
#   4. accepted/caller_region.elisa, whose functions build arrays in the region their caller
#      passes in, reads them back unharmed at -O0 and -O2 after freed memory was used again.
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
FIXTURES="$ROOT/test/repro/borrow_and_escape_suites/region_array_store"

ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
stage0="$ELISACORE_BIN"
[[ -x "$stage0" ]] || { echo "region-array-store FAIL: missing stage0 at $stage0" >&2; exit 2; }

# stage0 writes a ZERO-BYTE object for a source under /private/tmp; keep outputs under /tmp.
work="$(mktemp -d /tmp/region_array_store.XXXXXX)"
trap 'rm -rf "$work"' EXIT INT TERM HUP
failed=0
count=0
fail() { echo "  FAIL $1"; failed=$((failed + 1)); }

# compile NAME FIXTURE COMPILER...: prints "rejected" or "accepted", and leaves the error
# lines, their source path stripped, in $work/NAME.errors. A compiler that fails but writes
# an object, or succeeds without one, is "inconsistent".
compile() {
    local name="$1" fixture="$2"; shift 2
    local object="$work/$name.o" status
    rm -f "$object"
    "$@" -emit obj -o "$object" "$fixture" > "$work/$name.log" 2>&1; status=$?
    grep -v 'warning:' "$work/$name.log" | sed -E 's#^.*\.elisa:##' > "$work/$name.errors"
    if [[ $status -ne 0 && ! -s "$object" ]]; then echo rejected
    elif [[ $status -eq 0 && -s "$object" ]]; then echo accepted
    else echo inconsistent; fi
}

for expected in rejected accepted; do
    for fixture in "$FIXTURES/$expected"/*.elisa; do
        name="$expected/$(basename "$fixture")"
        count=$((count + 1))
        for compiler in stage0 stage1; do
            command=("$stage0")
            [[ "$compiler" == stage0 ]] || command=(bash "$ROOT/scripts/elisac_stage1.sh")
            outcome="$(compile "$compiler" "$fixture" "${command[@]}")"
            [[ "$outcome" == "$expected" ]] || { fail "$name: $compiler $outcome it"; head -3 "$work/$compiler.errors"; }
        done
        if [[ "$expected" == rejected ]] && ! diff "$work/stage0.errors" "$work/stage1.errors" > "$work/diff"; then
            fail "$name: diagnostics differ (< stage0, > stage1)"; sed 's/^/      /' "$work/diff"
        fi
    done
done

count=$((count + 1))
for compiler in stage0 stage1; do
    command=("$stage0")
    [[ "$compiler" == stage0 ]] || command=(bash "$ROOT/scripts/elisac_stage1.sh")
    outcome="$(compile "$compiler" "$FIXTURES/self_containing_struct.elisa" "${command[@]}")"
    [[ "$outcome" == rejected ]] && grep -q 'struct "Link" cannot contain "Link" by value' "$work/$compiler.errors" \
        || { fail "self_containing_struct.elisa: $compiler does not report it"; head -3 "$work/$compiler.errors"; }
done

for level in 0 2; do
    program="$work/caller_region.O$level"
    if ! bash "$ROOT/scripts/elisac_stage1.sh" -emit exe "-O$level" -o "$program" "$FIXTURES/accepted/caller_region.elisa" > "$work/run.log" 2>&1; then
        fail "caller_region.elisa: does not build at -O$level"; grep -v 'warning:' "$work/run.log" | head -3
        continue
    fi
    "$program"; status=$?
    [[ $status -eq 0 ]] || fail "caller_region.elisa: exit $status at -O$level"
done

if [[ $failed -ne 0 ]]; then
    echo "region-array-store: $failed checks of $count fixtures FAILED"
    exit 1
fi
echo "region-array-store OK ($count fixtures agree with stage0)"
