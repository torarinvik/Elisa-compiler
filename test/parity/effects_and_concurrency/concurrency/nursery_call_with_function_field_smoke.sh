#!/usr/bin/env bash
# A call inside a `nursery` may take a struct made before it that holds a function value, by
# value or by reference: the function cannot reach the nursery's pool. The backend declined it.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-nursery-field.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

cat >"$WORK/field.elisa" <<'ELISA'
include "std:elisacore_runtime_concurrency.elisa"
include "std:elisacore_runtime_prelude.elisa"
include "std:collections.elisa"
include "std:elisacore_runtime_strings.elisa"

struct Work:
    value: i32
    step: fn(i32) -> i32

def twice(value: i32) -> i32:
    value * 2

def visit(value: i64) -> void:
    _ = value

def by_reference(work: Work&) -> i32:
    work.step(work.value)

def by_value(work: Work) -> i32:
    work.step(work.value)

def beside(work: Work&) -> i32 can[Global{Read,Write}, Parallel]:
    copy = Work{value: 10, step: twice}
    total: mutable i32 = 0
    nursery workers(1):
        submit visit(1)
        total <- by_reference(work) + by_value(copy) + by_reference(&copy)
    total

def main() -> i32 can[Global{Read,Write}, Parallel]:
    work = Work{value: 1, step: twice}
    beside(&work) can Global{Read,Write}
ELISA
"$STAGE1" -emit exe -o "$WORK/field" "$WORK/field.elisa"
answer=0
"$WORK/field" || answer=$?
[[ "$answer" == 42 ]] || { echo "nursery call with a function field answered $answer, not 42" >&2; exit 1; }
echo "nursery call with a function field smoke OK"
