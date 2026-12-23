#!/usr/bin/env bash
# A nursery worker may borrow a read-only view of storage declared before the nursery, and
# the nursery body must not write that storage while a worker can still read it: after the
# submit, or in a loop of the body that also submits it. Both compilers accept the same
# borrows and report the same races at the same positions, and the accepted program runs.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/nursery-borrow-race.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "nursery borrow race smoke FAIL: $1" >&2; exit 1; }
[[ -x "$STAGE1" ]] || fail "stage1 unavailable"

# Both compilers read the same program: `std:` names each compiler's own runtime.
write_program() {
    cat >"$WORK/$1.body"
    { printf 'include "std:elisacore_runtime_concurrency.elisa"\ninclude "std:elisacore_runtime_prelude.elisa"\n'; cat "$WORK/$1.body"; } >"$WORK/$1.elisa"
}

write_program races <<'ELISA'
def first(bytes: sview) -> i64:
    return bytes[0].i64()

def total(values: view[f32]) -> i64:
    return values[0].i64()

def write_after_submit() -> i64:
    can Parallel, Memory.Allocate, Abort.Panic:
        buffer: mutable darray[u8] = [65.u8(), 66.u8()]
        bytes: sview = buffer.as_sview()
        nursery workers(2):
            submit first(bytes)
            buffer[0] <- 67.u8()
        return 0

def write_in_submitting_loop() -> i64:
    can Parallel, Memory.Allocate, Abort.Panic:
        buffer: mutable darray[u8] = [65.u8(), 66.u8()]
        bytes: sview = buffer.as_sview()
        nursery workers(2):
            for round in 0..<4:
                buffer[0] <- 67.u8()
                submit first(bytes)
        return 0

def grow_after_submit() -> i64:
    can Parallel, Memory.Allocate, Abort.Panic:
        data: mutable darray[f32] = [1.0, 2.0]
        nursery workers(2):
            submit total(data[0:2])
            data.push(3.0)
        return 0
ELISA

write_program borrows <<'ELISA'
def total(values: view[f32]) -> i64:
    sum: mutable f32 = 0.0
    for value in values |sum|:
        sum <- sum + value
    return sum.i64()

def lend_parameter(values: view[f32]) -> i64:
    can Parallel, Memory.Allocate, Abort.Panic:
        nursery workers(2):
            submit total(values)
            submit total(values[1:2])
        return total(values)

def main() -> i64:
    can Parallel, Memory.Allocate, Abort.Panic:
        data: mutable darray[f32] = [1.0, 2.0, 3.0]
        data[0] <- 4.0
        data.push(5.0)
        other: mutable darray[f32] = [0.0]
        nursery workers(2):
            other[0] <- 1.0
            for start in 0..<3.usize():
                submit total(data[start:4])
            other[0] <- 2.0
        data[1] <- 6.0
        return 0 if lend_parameter(data[0:4]) == 18 else 1
ELISA

# `LINE:COLUMNS: message` of every error, without the path.
errors_of() {
    grep -v 'warning:' "$1" | grep -E '^[^ ]+:[0-9]+:' | sed -E 's|^.*\.elisa:||' | sort
}

"$ELISACORE_BIN" -emit semantic "$WORK/races.elisa" >/dev/null 2>"$WORK/races.stage0" || true
"$STAGE1" -emit obj -o "$WORK/races.o" "$WORK/races.elisa" >"$WORK/races.stage1" 2>&1 && fail "stage1 accepted writes that race with a worker"
errors_of "$WORK/races.stage0" >"$WORK/races.stage0.errors"
errors_of "$WORK/races.stage1" >"$WORK/races.stage1.errors"
[[ "$(grep -c 'races with that worker' "$WORK/races.stage0.errors")" -eq 3 ]] || { cat "$WORK/races.stage0" >&2; fail "stage0 did not report the three races"; }
# Stage0 adds that the view a worker holds is no longer good after the push. The race at the
# push says the same, and Stage1 leaves it at that.
grep -v '^32:30-31: view "data\[0:2\]" cannot be used: storage dependency facts were invalidated by darray push of data' "$WORK/races.stage0.errors" >"$WORK/races.stage0.writes" || true
diff -u "$WORK/races.stage0.writes" "$WORK/races.stage1.errors" >&2 || fail "the compilers report the races differently"
echo "  races: both compilers report the same three writes"

"$ELISACORE_BIN" -emit semantic "$WORK/borrows.elisa" >/dev/null 2>"$WORK/borrows.stage0" || { cat "$WORK/borrows.stage0" >&2; fail "stage0 refused the borrows"; }
[[ -z "$(errors_of "$WORK/borrows.stage0")" ]] || { cat "$WORK/borrows.stage0" >&2; fail "stage0 reported an error for the borrows"; }
"$STAGE1" -emit exe -o "$WORK/borrows" "$WORK/borrows.elisa" >"$WORK/borrows.stage1" 2>&1 || { cat "$WORK/borrows.stage1" >&2; fail "stage1 refused the borrows"; }
"$WORK/borrows" || fail "the workers that borrow views did not compute the expected total"
echo "  borrows: both compilers accept them and the program runs"
echo "nursery borrow race smoke OK"
