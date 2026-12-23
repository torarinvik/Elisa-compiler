#!/usr/bin/env bash
# A program that calls a function which no object defines does not link, and the linker says
# which one is missing, on every host. It used to link on Linux and call address zero.
# `-emit exe` and the flags that scripts/platform.sh gives to other links must both refuse.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
CLANG="${ELISA_CLANG:-clang}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-missing-extern.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "missing extern link smoke FAIL: $1" >&2; exit 1; }

cat >"$WORK/caller.elisa" <<'ELISA'
extern missing_function(value: i32) -> i32

def main() -> i32:
    missing_function(41) - 42
ELISA
printf 'int missing_function(int value) { return value + 1; }\n' >"$WORK/present.c"
"$CLANG" -c -o "$WORK/present.o" "$WORK/present.c"

compile() { bash "$ROOT/scripts/elisac_stage1.sh" "$@" "$WORK/caller.elisa"; }

# link_as_scripts OUTPUT OBJECT...
link_as_scripts() {
    local output="$1"
    shift
    # shellcheck disable=SC2086
    "$CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$output" "$@" "$RUNTIME" -lm
}

# refused NAME COMMAND...: COMMAND fails, names the function and leaves no program NAME.
refused() {
    local name="$1"
    shift
    ! "$@" >"$WORK/log" 2>&1 || fail "$name linked without the function"
    grep -q missing_function "$WORK/log" || { cat "$WORK/log" >&2; fail "$name does not say what is missing"; }
    [[ ! -e "$WORK/$name" ]] || fail "$name was left behind"
}

refused exe compile -emit exe -o "$WORK/exe"
compile -emit obj -o "$WORK/caller.o" >/dev/null 2>&1 || fail "the object was not written"
refused scripts link_as_scripts "$WORK/scripts" "$WORK/caller.o"

compile -emit exe -link "$WORK/present.o" -o "$WORK/exe" >"$WORK/log" 2>&1 || { cat "$WORK/log" >&2; fail "it does not link with the function"; }
"$WORK/exe" || fail "the program ends with $? beside the function"
link_as_scripts "$WORK/scripts" "$WORK/caller.o" "$WORK/present.o" || fail "the scripts' flags do not link with the function"
"$WORK/scripts" || fail "the program linked with the scripts' flags ends with $?"
echo "missing extern link smoke OK"
