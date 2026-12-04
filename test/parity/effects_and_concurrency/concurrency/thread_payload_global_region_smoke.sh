#!/usr/bin/env bash
# A struct field whose view lives in a program-lived `global region` crosses a thread
# boundary like a `static` reference; the same view in an ordinary field stays
# frame-bound and is refused. A growable container (darray, dict) is refused whatever
# its region: the copied payload would share its backing buffer with the submitter.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/thread-payload-global-region.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "thread payload global region smoke FAIL: $1" >&2; exit 1; }
[[ -x "$STAGE1" ]] || fail "stage1 unavailable"

# write_case NAME FIELD_TYPE VALUE: a payload struct with one field of FIELD_TYPE,
# built from VALUE and submitted to a worker inside a pool block.
write_case() {
    {
        for unit in elisacore_runtime_concurrency elisacore_runtime_prelude collections elisacore_runtime_strings; do
            printf 'include "std:%s.elisa"\n' "$unit"
        done
        cat <<ELISA
global region program

struct Payload:
    item: $2

def use_payload(payload: Payload) -> usize:
    7

def main() -> i32:
    can Parallel, Memory.Allocate, Abort.Panic:
        pool workers(2):
            task: Task[usize, Pending] = submit[workers] use_payload(Payload{item: $3})
            _ = pool_await(move task)
    0
ELISA
    } >"$WORK/$1.elisa"
}

expect_accepted() {
    write_case "$1" "$2" "$3"
    "$STAGE1" -emit obj -o "$WORK/$1.o" "$WORK/$1.elisa" >"$WORK/$1.log" 2>&1 || {
        cat "$WORK/$1.log" >&2
        fail "a payload field of type \`$2\` was refused"
    }
}

expect_refused() {
    write_case "$1" "$2" "$3"
    if "$STAGE1" -emit obj -o "$WORK/$1.o" "$WORK/$1.elisa" >"$WORK/$1.log" 2>&1; then
        fail "a payload field of type \`$2\` was accepted"
    fi
    grep -q 'not structurally shareable across threads' "$WORK/$1.log" || {
        cat "$WORK/$1.log" >&2
        fail "the \`$2\` field was refused for another reason"
    }
}

expect_accepted global_view 'sview @program' '"text"'
expect_accepted plain_view_literal 'sview' '"text"'
expect_refused plain_view_elements 'darray[sview]' '[]'
expect_refused global_view_elements 'darray[sview @program] @program' '[]'
expect_refused plain_numbers 'darray[i64]' '[1, 2]'
expect_refused global_numbers 'darray[i64] @program' '[1, 2]'
expect_refused global_table 'dict[i64, i64] @program' '{1: 2}'
echo "thread payload global region smoke OK"
