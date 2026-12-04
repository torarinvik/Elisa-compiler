#!/usr/bin/env bash
# A nursery is written `nursery:`, `nursery workers(N):` or `nursery on(pool):` (docs/09).
# `workers` is part of that syntax, not a name: the nursery's pool has a name no source can
# spell, so the body may read a local called `workers`, and the program runs on both
# compilers. Any other word after `nursery` does not open a nursery: `nursery crew(n):` is
# read as an expression, and both compilers refuse it with the same first error.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
CLANG="${ELISA_CLANG:-clang}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/nursery-headers.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "nursery headers smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

# Each compiler gets its own runtime in a two-line header, so both see the same lines.
write_program() {
    cat >"$WORK/$1.body"
    { printf 'include "%s/compiler/runtime/elisacore_std/elisacore_runtime.elisa"\n\n' "$ELISA_CORE"; cat "$WORK/$1.body"; } >"$WORK/$1.stage0.elisa"
    { printf 'include "std:elisacore_runtime_concurrency.elisa"\ninclude "std:elisacore_runtime_prelude.elisa"\n'; cat "$WORK/$1.body"; } >"$WORK/$1.elisa"
}

# `LINE:COLUMNS: message` of the first error, without the path.
first_error_of() {
    grep -v 'warning:' "$1" | grep -E '^[^ ]+:[0-9]+:' | head -n 1 | sed -E 's|^.*\.elisa:||'
}

write_program named_local <<'ELISA'
def visit(index: usize) -> void:
    _ = index

# The body reads the parameter `workers`; the nursery's pool does not hide it.
def visit_all(workers: usize) -> usize:
    can Parallel:
        nursery workers(workers):
            for worker in 0..<workers:
                submit visit(worker)
    workers

def main() -> i32:
    0 if visit_all(3) == 3 else 1
ELISA

write_program other_word <<'ELISA'
def visit(index: usize) -> void:
    _ = index

def visit_all(count: usize) -> void:
    can Parallel:
        nursery crew(count):
            visit(count)

def main() -> i32:
    0
ELISA

"$ELISACORE_BIN" -emit obj -o "$WORK/named_local.stage0.o" "$WORK/named_local.stage0.elisa" >"$WORK/named_local.stage0" 2>&1 || { cat "$WORK/named_local.stage0" >&2; fail "stage0 refused a nursery whose body reads a local called workers"; }
"$CLANG" -o "$WORK/named_local.stage0" "$WORK/named_local.stage0.o" -lpthread || fail "stage0's program does not link"
"$WORK/named_local.stage0" || fail "stage0's program did not return 0"
"$STAGE1" -emit exe -o "$WORK/named_local" "$WORK/named_local.elisa" >"$WORK/named_local.stage1" 2>&1 || { cat "$WORK/named_local.stage1" >&2; fail "stage1 refused a nursery whose body reads a local called workers"; }
"$WORK/named_local" || fail "stage1's program did not return 0"
echo "  workers: the body reads a local of that name, and the program runs on both compilers"

"$ELISACORE_BIN" -emit obj -o "$WORK/other_word.stage0.o" "$WORK/other_word.stage0.elisa" >"$WORK/other_word.stage0" 2>&1 && fail "stage0 accepted nursery crew(count):"
"$STAGE1" -emit obj -o "$WORK/other_word.o" "$WORK/other_word.elisa" >"$WORK/other_word.stage1" 2>&1 && fail "stage1 accepted nursery crew(count):"
stage0_error="$(first_error_of "$WORK/other_word.stage0")"
stage1_error="$(first_error_of "$WORK/other_word.stage1")"
[[ -n "$stage0_error" && "$stage0_error" == "$stage1_error" ]] || {
    cat "$WORK/other_word.stage0" "$WORK/other_word.stage1" >&2
    fail "the compilers refuse nursery crew(count): differently: '$stage0_error' and '$stage1_error'"
}
echo "  crew: both compilers refuse it with: $stage1_error"
echo "nursery headers smoke OK"
