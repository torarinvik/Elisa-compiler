#!/usr/bin/env bash
# A nursery the backend cannot lower must say why: the concurrency runtime is
# not included, or the block's pool name hides a local the body still needs.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/nursery-decline.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "nursery decline reason smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

expect_reason() {
    local name="$1" reason="$2"
    if "$STAGE1" -emit obj -o "$WORK/$name.o" "$WORK/$name.elisa" >"$WORK/$name.log" 2>&1; then
        fail "$name compiled, but its nursery cannot be lowered"
    fi
    grep -Fq "$reason" "$WORK/$name.log" || {
        cat "$WORK/$name.log" >&2
        fail "$name did not report: $reason"
    }
}

cat >"$WORK/visits.elisa" <<'ELISA'
def visit(index: usize) -> usize:
    index

def visit_all(workers: usize) -> bool:
    can Parallel:
        nursery workers(workers):
            for worker in 0..<workers:
                submit visit(worker)
    true
ELISA

cp "$WORK/visits.elisa" "$WORK/missing_runtime.elisa"
expect_reason missing_runtime 'include "std:elisacore_runtime_concurrency.elisa"'

{
    for unit in elisacore_runtime_concurrency elisacore_runtime_prelude collections elisacore_runtime_strings; do
        printf 'include "std:%s.elisa"\n' "$unit"
    done
    cat "$WORK/visits.elisa"
} >"$WORK/hidden_local.elisa"
expect_reason hidden_local 'hides the local of that name'

sed 's/workers: usize/worker_count: usize/; s/workers(workers)/workers(worker_count)/; s/0\.\.<workers/0..<worker_count/' "$WORK/hidden_local.elisa" >"$WORK/renamed.elisa"
"$STAGE1" -emit obj -o "$WORK/renamed.o" "$WORK/renamed.elisa" >"$WORK/renamed.log" 2>&1 || {
    cat "$WORK/renamed.log" >&2
    fail "a nursery with the runtime included and no hidden local did not compile"
}
echo "nursery decline reason smoke OK"
