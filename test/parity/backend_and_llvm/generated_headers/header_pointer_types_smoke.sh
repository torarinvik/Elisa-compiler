#!/usr/bin/env bash
# A generated header names the exact C type of every integer, also behind a pointer, in an array
# or under an alias, and `const` where a reference is not mutable. A C program that is compiled
# against it, where a wrong type is an error, reads and writes through each of them.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
FOLDER="$ROOT/test/repro/foreign_interfaces/exports_headers_and_linking"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-header-pointers.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "header pointer types smoke FAIL: $1" >&2; exit 1; }

for mode in header:h obj:o; do
    bash "$ROOT/scripts/elisac_stage1.sh" -emit "${mode%:*}" -o "$WORK/header_pointer_types.${mode#*:}" "$FOLDER/header_pointer_types.elisa" >"$WORK/log" 2>&1 ||
        { cat "$WORK/log" >&2; fail "no ${mode%:*} was written"; }
done

# The words themselves, since uint64_t and uintptr_t are one type on some hosts.
while IFS= read -r line; do
    grep -qF -- "$line" "$WORK/header_pointer_types.h" || { cat "$WORK/header_pointer_types.h" >&2; fail "the header does not say: $line"; }
done <<'HEADER'
    uint64_t *words;
    const uint64_t *read_only;
    int64_t *signed_only;
    uintptr_t *sizes;
    const uintptr_t *sizes_only;
    intptr_t *steps;
    uint64_t count;
    uint64_t table[3];
    uint64_t aliased;
    uint64_t aliases[2];
    uint64_t kind;
    void *raw;
extern uint64_t last_seen;
extern int64_t read_marks[2];
HEADER

"${ELISA_CLANG:-clang}" -std=c11 -Wall -Wextra -Werror -I "$WORK" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/caller" \
    "$FOLDER/header_pointer_types.c" "$WORK/header_pointer_types.o" "$RUNTIME" -lm || fail "the C caller does not compile"
status=0
"$WORK/caller" || status=$?
[[ "$status" == 0 ]] || fail "check $status of the C caller found a wrong value"
"${ELISA_CLANG:-clang}" -x c++ -fsyntax-only "$WORK/header_pointer_types.h" || fail "the header is no C++"
echo "header pointer types smoke OK"
