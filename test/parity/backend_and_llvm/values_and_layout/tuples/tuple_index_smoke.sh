#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `pair[0]` on a tuple reads the element at that position, like `pair._0`.
#
# Both compilers must accept the programs tuple_index_run and tuple_index_place_run of
# test/parity/fixtures/tuples, which return 0 at -O0 and at -O2. Both must refuse each line of
# the table below: a position that the tuple does not have or that is not a constant integer,
# and a write to an element, by position or by name, as the fields of a tuple are immutable.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
REPO_ROOT="$ROOT"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
source "$ROOT/test/parity/shared/run_timeout.sh"
STAGE1_BIN="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tuple-index.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "tuple index smoke FAIL: $1" >&2; exit 1; }
[[ -x "$STAGE1_BIN" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

# Compile SOURCE to $WORK/program.o with COMPILER (stage0 or stage1) at LEVEL, writing its
# diagnostics to $WORK/log.
compile_object() {
    local compiler="$1" source="$2" level="$3"
    local -a command=("$ROOT/scripts/elisac_stage1.sh")
    [[ "$compiler" == stage0 ]] && command=(env ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN")
    rm -f "$WORK/program.o"
    elisa_run_timeout 60 "${command[@]}" -emit obj "$level" -o "$WORK/program.o" "$source" >"$WORK/log" 2>&1
}

for program in tuple_index_run tuple_index_place_run; do
    for compiler in stage0 stage1; do
        for level in -O0 -O2; do
            compile_object "$compiler" "$ROOT/test/parity/fixtures/tuples/$program.elisa" "$level" ||
                fail "$compiler $level refused $program: $(cat "$WORK/log")"
            if [[ ! -x "$CLANG" || ! -f "$RUNTIME" ]]; then
                echo "  no runtime object to link: $program was not run"
                continue
            fi
            "$CLANG" $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/program.o" "$RUNTIME" || fail "$compiler $level: $program does not link"
            status=0
            elisa_run_timeout 10 "$WORK/program" || status=$?
            [[ "$status" == 0 ]] || fail "$compiler $level: check $status of $program failed"
        done
    done
done

# Write STATEMENT into a function that holds a tuple `pair` of two integers, a tuple `row` with
# a darray, and an integer local `index`, which hides a constant of that name.
write_program() {
    cat >"$WORK/statement.elisa" <<PROGRAM
const index: i64 = 0
const FLAG: bool = true

def main() -> i64:
    index: i64 = 0
    pair: mutable (a: i64, b: i64) = (4, 5)
    values: darray[i64] = [1]
    row: mutable (a: darray[i64], b: i64) = (values, 2)
    $1
    pair.a + index
PROGRAM
}

write_program 'held = pair[1]'
for compiler in stage0 stage1; do
    compile_object "$compiler" "$WORK/statement.elisa" -O0 || fail "$compiler refused the program around each statement: $(cat "$WORK/log")"
done

# A refusal has an error message; a crash or a timeout (a status of 124 or more) is not one.
refused=0
while IFS= read -r statement; do
    write_program "$statement"
    for compiler in stage0 stage1; do
        status=0
        compile_object "$compiler" "$WORK/statement.elisa" -O0 || status=$?
        [[ "$status" != 0 ]] || fail "$compiler accepted: $statement"
        (( status < 124 )) && [[ -s "$WORK/log" ]] || fail "$compiler ended with status $status on: $statement"
    done
    refused=$((refused + 1))
done <<'STATEMENTS'
held = pair[2]
held = pair[-1]
held = (4, 5)[2]
held = pair[18446744073709551616]
held = pair[index]
held = pair[index + 1]
held = pair[1.0]
held = pair[true]
held = pair[FLAG]
held = pair["a"]
held = pair['a']
_ = pair[7]
pair[0] <- 3
pair[1] += 4
pair.a <- 3
pair.b += 4
pair[2] <- 3
pair[index] <- 3
pair[0] <- "a"
number: i64 = ("a", index)[0]
row[0].push(4)
held = row[0].pop()
STATEMENTS

# A tuple element that refers to a local may not leave the function.
cat >"$WORK/escape.elisa" <<'PROGRAM'
def leak() -> i64&:
    value: mutable i64 = 4
    pair = (&value, 3)
    pair[0]

def main() -> i64:
    leak()
PROGRAM
for compiler in stage0 stage1; do
    compile_object "$compiler" "$WORK/escape.elisa" -O0 && fail "$compiler let a reference to a local escape through a tuple"
    grep -q 'reference into function-local storage' "$WORK/log" || fail "$compiler refused the escape for another reason: $(cat "$WORK/log")"
done

echo "tuple index smoke OK: elements read by position at O0/O2, $refused other uses refused by both compilers"
