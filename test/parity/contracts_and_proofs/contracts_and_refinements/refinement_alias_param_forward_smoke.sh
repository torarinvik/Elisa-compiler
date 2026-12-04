#!/usr/bin/env bash
# A parameter typed with a refinement alias (`type Dimension = usize is
# Positive`) carries the law, so passing it on to a parameter of the same
# type needs no `requires` and draws no warning. An unrefined parameter passed
# to the same position is still reported.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/refinement-alias-forward.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "refinement alias param forward smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

write_fixture() {
    cat >"$WORK/$1.elisa" <<ELISA
law Positive(self: $2) = self > 0
type Dimension = $2 is Positive

def inner(batch: Dimension) -> $2:
    batch + 1

def outer(batch: $3) -> $2:
    inner(batch)

module Shapes:
    public:
        def widened(batch: $3) -> $2:
            inner(batch) + 1

def main() -> i32:
    0 if outer(3) == 4 and Shapes::widened(3) == 5 else 1
ELISA
}

unproven_count() {
    "$STAGE1" -emit exe -o "$WORK/$1" "$WORK/$1.elisa" >"$WORK/$1.log" 2>&1 || {
        cat "$WORK/$1.log" >&2
        fail "$1 did not compile"
    }
    "$WORK/$1" || fail "$1 computed the wrong value"
    grep -c 'could not be proven statically' "$WORK/$1.log" || true
}

for base in usize i64; do
    write_fixture "forward_$base" "$base" Dimension
    [[ "$(unproven_count "forward_$base")" -eq 0 ]] || {
        cat "$WORK/forward_$base.log" >&2
        fail "a $base refinement alias passed on to the same alias was reported as unproven"
    }
done

write_fixture unrefined i64 i64
[[ "$(unproven_count unrefined)" -eq 2 ]] || {
    cat "$WORK/unrefined.log" >&2
    fail "an unrefined parameter passed to a refined one must be reported at both calls"
}

echo "refinement alias param forward smoke OK"
