#!/usr/bin/env bash
# Functions of a unit that go by names of C functions. An `extern` still reaches C's function,
# in whichever order the two are declared, a call picks between them by the module it is in and
# by its arguments, and no object gives such a function to the C calls of another. Stage0 mixes
# the two up, so the programs check their own answers: each returns 0, or the number of the
# check that failed.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
fixtures="$ROOT/test/fixtures/backend/c_symbols"
clang="${CLANG:-clang}"
work="$(mktemp -d "${TMPDIR:-/tmp}/elisa-c-symbols.XXXXXX")"
trap 'rm -rf "$work"' EXIT INT TERM HUP

fail() { printf 'c symbol names smoke: %s\n' "$1" >&2; exit 1; }

compile() { # OUTPUT KIND LEVEL SOURCE [JOBS]
    ELISA_STAGE1_JOBS="${5:-1}" bash "$ROOT/scripts/elisac_stage1.sh" -emit "$2" "-O$3" -o "$1" "$4" > "$work/build.log" 2>&1 || {
        cat "$work/build.log" >&2
        fail "$(basename "$4") did not build at -O$3"
    }
}

runs() { # PROGRAM WHAT
    local status=0
    "$1" > "$work/output" || status=$?
    [[ "$status" == 0 ]] || fail "$2 failed check $status"
}

# Whether OBJECT defines a symbol NAME that other objects can see.
defines() { # OBJECT NAME
    nm "$1" 2> /dev/null | grep -Eq "^[0-9a-fA-F]+ [ABCDGRSTVW] _?$2\$"
}

for program in functions_beside_externs functions_in_modules linked_definitions references_beside_externs; do
    for level in 0 2; do
        compile "$work/$program" exe "$level" "$fixtures/$program.elisa"
        runs "$work/$program" "$program at -O$level"
    done
done

# The std's own functions of such names, BigInt's `pow` and `abs` and the sets' `remove`, beside
# C's in either order.
body='
def main() -> i32 can[Abort.Panic, Memory.Allocate]:
    return 1 if pow(BigInt(3), 4) != 81 or BigInt(3).pow(2) != 9
    return 2 if abs(BigInt(-3)) != 3 or BigInt(-4).abs() != 4
    return 3 if POWER(2.0, 10.0) < 1023.9 or POWER(2.0, 10.0) > 1024.1
    return 4 if MAGNITUDE((-7).i32()) != 7
    numbers: mutable set[i64] = {1, 2, 3}
    return 5 if not remove(&numbers, 2) or not numbers.remove(3) or numbers.count != 1
    return 6 if DELETE("/no/such/file") != -1
    0'
include='include "std:elisacore_bigint.elisa"
include "std:collections.elisa"'
own='extern pow(base: f64, exponent: f64) -> f64
extern abs(value: i32) -> i32
extern remove(path: cstr) -> i32'
linked='@link_name("pow")
extern power(base: f64, exponent: f64) -> f64
@link_name("abs")
extern magnitude(value: i32) -> i32
@link_name("remove")
extern delete(path: cstr) -> i32'
own_body="${body//POWER/pow}"
own_body="${own_body//MAGNITUDE/abs}"
own_body="${own_body//DELETE/remove}"
linked_body="${body//POWER/power}"
linked_body="${linked_body//MAGNITUDE/magnitude}"
linked_body="${linked_body//DELETE/delete}"
printf '%s\n' "$include" "$own" "$own_body" > "$work/own_after.elisa"
printf '%s\n' "$own" "$include" "$own_body" > "$work/own_before.elisa"
printf '%s\n' "$include" "$linked" "$linked_body" > "$work/linked_after.elisa"
printf '%s\n' "$linked" "$include" "$linked_body" > "$work/linked_before.elisa"
for order in own_after own_before linked_after linked_before; do
    for level in 0 2; do
        compile "$work/$order" exe "$level" "$work/$order.elisa"
        runs "$work/$order" "the std beside C's functions, $order at -O$level"
    done
done

# A library linked into a C program, as an object, in an archive and emitted in parts.
"$clang" -c -o "$work/program.o" "$fixtures/library_names.c"
runtime="$ROOT/build/runtime/elisacore_runtime.o"
for kind in 0 2 "2 parts"; do
    read -r level parts <<< "$kind"
    library="$work/library$level$parts.o"
    compile "$library" obj "$level" "$fixtures/library_names.elisa" "${parts:+3}"
    defines "$library" strlen || fail "the exported strlen is missing at -O$kind"
    for name in pow abs read write index; do
        ! defines "$library" "$name" || fail "$name is visible outside its object at -O$kind"
    done
    rm -f "$work/library.a"
    ar rcs "$work/library.a" "$library"
    for linked_library in "$library" "$work/library.a"; do
        # shellcheck disable=SC2086
        "$clang" -o "$work/program" "$work/program.o" "$linked_library" "$runtime" ${ELISA_LINK_EXE_FLAGS:-} -lm
        runs "$work/program" "the C program with $(basename "$linked_library") at -O$kind"
    done
done

# An export that passes a protocol's package is for another object of Elisa, which calls it by
# its name. C has no such functions, so it never takes the place of C's.
for level in 0 2; do
    for unit in provider client; do
        compile "$work/$unit$level.o" obj "$level" "$fixtures/protocol_$unit.elisa"
    done
    for name in labs write; do
        ! defines "$work/provider$level.o" "$name" || fail "$name of a protocol is visible as C's at -O$level"
    done
    # shellcheck disable=SC2086
    "$clang" -o "$work/protocol" "$work/provider$level.o" "$work/client$level.o" "$runtime" ${ELISA_LINK_EXE_FLAGS:-}
    runs "$work/protocol" "a protocol's functions of another object at -O$level"
done

# In a module such a function belongs to its object, like those made for an effect, so two
# objects that include one module can be linked with each other.
"$clang" -c -o "$work/module_program.o" "$fixtures/protocol_module.c"
for unit in first second; do
    compile "$work/module_$unit.o" obj 2 "$fixtures/protocol_module_$unit.elisa"
done
# shellcheck disable=SC2086
"$clang" -o "$work/module" "$work/module_program.o" "$work/module_first.o" "$work/module_second.o" "$runtime" ${ELISA_LINK_EXE_FLAGS:-}
runs "$work/module" 'two objects that include one module with a protocol'

# A C symbol that the unit defines with one signature and declares with another is refused.
cat > "$work/conflict.elisa" <<'SOURCE'
@link_name("shared_number")
def number(value: i64) -> i64:
    value

extern shared_number(value: f64) -> f64

def main() -> i32:
    0
SOURCE
if bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$work/conflict.o" "$work/conflict.elisa" > "$work/build.log" 2>&1; then
    fail 'a definition and an extern of one symbol may differ'
fi
grep -q 'conflict.elisa:5:.*extern link_name "shared_number" for "shared_number" has a signature that conflicts' "$work/build.log" || {
    cat "$work/build.log" >&2
    fail 'the conflict is not named'
}
echo 'c symbol names smoke OK'
