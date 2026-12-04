#!/usr/bin/env bash
# A module may submit a top-level struct of plain values to a worker: the
# shareability check must find the struct's declaration outside the module.
# Under -Wnever-leak=strict the standard library the unit includes must not
# be reported, since its locals are not the reader's to rewrite.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/thread-payload-module.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "thread payload module scope smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

{
    for unit in elisacore_runtime_concurrency elisacore_runtime_prelude collections elisacore_runtime_strings; do
        printf 'include "std:%s.elisa"\n' "$unit"
    done
    cat <<'ELISA'
struct Band:
    first: usize
    stop: usize

struct Borrowed:
    values: view[i64]

module Work:
    public:
        def count_all(total: usize, worker_count: usize) -> bool:
            can Parallel:
                nursery workers(worker_count):
                    for worker in 0..<worker_count:
                        submit count_band(Band{first: total * worker / worker_count, stop: total * (worker + 1) / worker_count})
            true

    private:
        def count_band(band: Band) -> usize:
            band.stop - band.first

def main() -> i32:
    0 if Work::count_all(100, 4) else 1
ELISA
} >"$WORK/plain.elisa"

"$STAGE1" -Wnever-leak=strict -emit exe -o "$WORK/plain" "$WORK/plain.elisa" >"$WORK/plain.log" 2>&1 || {
    cat "$WORK/plain.log" >&2
    fail "a module could not submit a top-level struct of plain values"
}
"$WORK/plain" || fail "the workers did not run to completion"
if grep -q 'elisacore_std' "$WORK/plain.log"; then
    cat "$WORK/plain.log" >&2
    fail "strict never-leak reported locals of the standard library"
fi

sed 's/submit count_band(Band{first: total \* worker \/ worker_count, stop: total \* (worker + 1) \/ worker_count})/submit sum_band(Borrowed{values: values})/; s/def count_all(total: usize, worker_count: usize)/def count_all(values: view[i64], worker_count: usize)/; s/def count_band(band: Band) -> usize:/def sum_band(band: Borrowed) -> usize:/; s/band.stop - band.first/band.values.len/; s/Work::count_all(100, 4)/true/' "$WORK/plain.elisa" >"$WORK/borrowed.elisa"
if "$STAGE1" -emit obj -o "$WORK/borrowed.o" "$WORK/borrowed.elisa" >"$WORK/borrowed.log" 2>&1; then
    fail "a module submitted a top-level struct that holds a borrowed view"
fi
grep -q 'not structurally shareable across threads' "$WORK/borrowed.log" || {
    cat "$WORK/borrowed.log" >&2
    fail "the borrowed view was refused for another reason"
}
echo "thread payload module scope smoke OK"
