#!/usr/bin/env bash
# A struct that this compiler cannot pass as C does is refused with the reason, whichever way it
# would cross: by an extern, an export or a function value. Passing it some other way would
# hand the other side garbage. A function that nothing calls costs nothing, so it may stay.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-struct-refusals.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "struct refusals smoke FAIL: $1" >&2; exit 1; }

compile() { # NAME
    bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$WORK/$1.o" "$WORK/$1.elisa" >"$WORK/$1.log" 2>&1
}

refuses() { # NAME REASON, with the program on standard input
    cat >"$WORK/$1.elisa"
    ! compile "$1" || fail "$1 was compiled"
    grep -q "$2" "$WORK/$1.log" || { cat "$WORK/$1.log" >&2; fail "$1 was refused without the reason: $2"; }
    [[ ! -e "$WORK/$1.o" ]] || fail "$1 was refused and still has an object"
}

aligned='@align(32)
struct Wide layout(c):
    first: i64
    second: i64
'
refuses extern_aligned 'take_wide (an aggregate aligned to more than 8 bytes' <<E2
$aligned
extern take_wide(value: Wide) -> i64

def main() -> i32:
    take_wide(Wide{first: 1, second: 2}).i32()
E2
refuses export_aligned 'give_wide (an aggregate aligned to more than 8 bytes' <<E2
$aligned
def make_wide() -> Wide:
    Wide{first: 1, second: 2}

export fn give_wide() -> Wide = make_wide
E2
refuses value_aligned 'an aggregate aligned to more than 8 bytes' <<E2
$aligned
def apply(action: fn(Wide) -> i64) -> i64:
    action(Wide{first: 1, second: 2})

def first_of(value: Wide) -> i64:
    value.first

def main() -> i32:
    apply(first_of).i32()
E2
refuses extern_half 'take_half (an aggregate holding an f16' <<'E2'
struct Half layout(c):
    value: f16

extern take_half(value: Half) -> i32

def main() -> i32:
    take_half(Half{value: 1.0})
E2
refuses extern_variadic 'show (a variadic function that passes a struct by value' <<'E2'
struct Pair layout(c):
    first: i32
    second: i32

extern show(value: Pair, ...) -> i32

def main() -> i32:
    show(Pair{first: 1, second: 2}, 3)
E2

cat >"$WORK/unused.elisa" <<E2
$aligned
extern take_wide(value: Wide) -> i64
extern read_wide(value: Wide&) -> i64

def main() -> i32:
    value: Wide = Wide{first: 1, second: 2}
    read_wide(&value).i32()
E2
compile unused || { cat "$WORK/unused.log" >&2; fail "a declaration that nothing calls was refused"; }
echo "struct refusals smoke OK"
