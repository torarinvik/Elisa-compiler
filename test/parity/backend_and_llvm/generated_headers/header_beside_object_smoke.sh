#!/usr/bin/env bash
# `-header FILE` beside `-emit obj` writes the object and the header that two compilations write,
# from one process and from two. Neither is written for a program that is refused.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
REPROS="$ROOT/test/repro/foreign_interfaces/exports_headers_and_linking"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
compile() { ELISA_STAGE1_BIN="$STAGE1" "$ROOT/scripts/elisac_stage1.sh" "$@"; }
fail() { echo "header_beside_object_smoke FAIL: $1" >&2; exit 1; }

for name in header_function_pointer exported_callback_parameters; do
    compile -O2 -emit obj -o "$WORK/alone.o" "$REPROS/$name.elisa"
    compile -emit header -o "$WORK/alone.h" "$REPROS/$name.elisa"
    for beside in 0 1; do
        rm -f "$WORK/both.o" "$WORK/both.h"
        ELISA_STAGE1_CHECK_BESIDE_GENERATION=$beside compile -O2 -emit obj -o "$WORK/both.o" -header "$WORK/both.h" "$REPROS/$name.elisa"
        cmp "$WORK/alone.o" "$WORK/both.o" || fail "another object of $name (beside: $beside)"
        cmp "$WORK/alone.h" "$WORK/both.h" || fail "another header of $name (beside: $beside)"
    done
done

# A header asked for once is not written by the next compilation.
rm "$WORK/both.h"
ELISA_STAGE1_HEADER_OUT="$WORK/both.h" compile -emit obj -o "$WORK/both.o" "$REPROS/header_function_pointer.elisa"
[[ ! -e "$WORK/both.h" ]] || fail "a header that this command line did not ask for"

# The opt-in cache holds objects alone, so it must not answer where a header is wanted too.
for _ in 1 2; do
    rm -f "$WORK/both.h"
    ELISA_STAGE1_CACHE=1 ELISA_STAGE1_CACHE_DIR="$WORK/cache" compile -emit obj -o "$WORK/both.o" -header "$WORK/both.h" \
        "$REPROS/header_function_pointer.elisa"
    cmp "$WORK/both.h" <(compile -emit header -o /dev/stdout "$REPROS/header_function_pointer.elisa") || fail "no header from the cache"
done

refused() {  # NAME MESSAGE OPTIONS...: neither output, and MESSAGE
    local name=$1 message=$2
    shift 2
    for beside in 0 1; do
        rm -f "$WORK/refused.o" "$WORK/refused.h"
        if ELISA_STAGE1_CHECK_BESIDE_GENERATION=$beside compile "$@" > "$WORK/log" 2>&1; then fail "$name was accepted"; fi
        grep -q -- "$message" "$WORK/log" || { cat "$WORK/log" >&2; fail "$name without its message"; }
        [[ ! -e "$WORK/refused.o" && ! -e "$WORK/refused.h" ]] || fail "$name left an output"
    done
}
printf 'def twice(value: i32) -> i32:\n    unknown * 2\n\nexport fn twice_value(value: i32) -> i32 = twice\n' > "$WORK/unknown.elisa"
refused "an unknown name" 'undefined identifier "unknown"' -emit obj -o "$WORK/refused.o" -header "$WORK/refused.h" "$WORK/unknown.elisa"
refused "another mode" "only for -emit obj" -emit llvm -o "$WORK/refused.o" -header "$WORK/refused.h" "$REPROS/header_function_pointer.elisa"
refused "no file" "missing value after -header" -emit obj -o "$WORK/refused.o" "$REPROS/header_function_pointer.elisa" -header
refused "a folder that is not there" "could not write the header" -emit obj -o "$WORK/kept.o" -header "$WORK/nowhere/refused.h" "$REPROS/header_function_pointer.elisa"
echo "header_beside_object_smoke OK: one compilation writes the object and the header of two"
