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
#      rejected with one error on each line marked `# refused`, two on each marked
#      `# refused twice`, and none on any other line;
#   2. every accepted/*.elisa is accepted and writes a non-empty object;
#   3. self_containing_struct.elisa is reported: the search for arrays inside a returned
#      struct must end in a struct that contains itself;
#   4. accepted/caller_region.elisa and accepted/made_in_the_store.elisa, whose functions build
#      values in the region their caller passes in, read them back unharmed at -O0 and -O2 after
#      freed memory was used again.
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
FIXTURES="$ROOT/test/repro/borrow_and_escape_suites/region_array_store"

work="$(mktemp -d "${TMPDIR:-/tmp}/region_array_store.XXXXXX")"
trap 'rm -rf "$work"' EXIT INT TERM HUP
failed=0
count=0
fail() { echo "  FAIL $1"; failed=$((failed + 1)); }

# compile FIXTURE: prints "rejected" or "accepted", and leaves the error lines, their source path
# stripped, in $work/errors. A compiler that fails but writes an object, or succeeds without one,
# is "inconsistent".
compile() {
    local object="$work/fixture.o" status
    rm -f "$object"
    bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$object" "$1" > "$work/log" 2>&1; status=$?
    grep -v 'warning:' "$work/log" | sed -E 's#^.*\.elisa:##' > "$work/errors"
    if [[ $status -ne 0 && ! -s "$object" ]]; then echo rejected
    elif [[ $status -eq 0 && -s "$object" ]]; then echo accepted
    else echo inconsistent; fi
}

for expected in rejected accepted; do
    for fixture in "$FIXTURES/$expected"/*.elisa; do
        name="$expected/$(basename "$fixture")"
        count=$((count + 1))
        outcome="$(compile "$fixture")"
        [[ "$outcome" == "$expected" ]] || { fail "$name: $outcome"; head -3 "$work/errors"; }
        [[ "$expected" == rejected ]] || continue
        awk '/# refused twice$/ { print NR } /# refused( twice)?$/ { print NR }' "$fixture" > "$work/marked"
        grep -oE '^[0-9]+:[0-9]' "$work/errors" | cut -d: -f1 | sort -n > "$work/refused"
        diff "$work/marked" "$work/refused" > "$work/diff" ||
            { fail "$name: refuses other lines (< marked, > refused)"; sed 's/^/      /' "$work/diff"; cat "$work/errors"; }
    done
done

count=$((count + 1))
outcome="$(compile "$FIXTURES/self_containing_struct.elisa")"
[[ "$outcome" == rejected ]] && grep -q 'struct "Link" cannot contain "Link" by value' "$work/errors" \
    || { fail "self_containing_struct.elisa is not reported"; head -3 "$work/errors"; }

for name in caller_region made_in_the_store; do
    for level in 0 2; do
        program="$work/$name.O$level"
        if ! bash "$ROOT/scripts/elisac_stage1.sh" -emit exe "-O$level" -o "$program" "$FIXTURES/accepted/$name.elisa" > "$work/run.log" 2>&1; then
            fail "$name.elisa: does not build at -O$level"; grep -v 'warning:' "$work/run.log" | head -3
            continue
        fi
        "$program"; status=$?
        [[ $status -eq 0 ]] || fail "$name.elisa: exit $status at -O$level"
    done
done

if [[ $failed -ne 0 ]]; then
    echo "region-array-store: $failed checks of $count fixtures FAILED"
    exit 1
fi
echo "region-array-store OK ($count fixtures)"
