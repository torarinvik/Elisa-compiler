#!/usr/bin/env bash
# A nursery without the concurrency runtime is refused and says what is missing: the
# runtime function that opens its pool is undefined, as stage0 reports it. With the runtime
# included the same nursery compiles, even though its body
# reads a parameter called `workers`: that word in the header is syntax, not the pool's name.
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
        fail "$name compiled without the runtime its nursery needs"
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
expect_reason missing_runtime 'undefined identifier "pool_new"'

{
    for unit in elisacore_runtime_concurrency elisacore_runtime_prelude collections elisacore_runtime_strings; do
        printf 'include "std:%s.elisa"\n' "$unit"
    done
    cat "$WORK/visits.elisa"
} >"$WORK/with_runtime.elisa"
"$STAGE1" -emit obj -o "$WORK/with_runtime.o" "$WORK/with_runtime.elisa" >"$WORK/with_runtime.log" 2>&1 || {
    cat "$WORK/with_runtime.log" >&2
    fail "a nursery with the runtime included did not compile"
}
echo "nursery decline reason smoke OK"
