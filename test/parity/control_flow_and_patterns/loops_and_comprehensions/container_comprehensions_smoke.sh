#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A comprehension builds one container: `[...]` a darray, `{value for ...}` a set and
# `{key: value for ...}` a dict. Given to a darray, set or dict it does not build, it is
# refused wherever the value goes: a typed local, a return, a function's last value, an
# assignment, an argument and a struct literal's field. Both compilers refuse each one in
# test/parity/fixtures/container_comprehensions/refused.elisa in the same words. The programs
# that fill each container from the comprehension that builds it run in the differential
# (test/differential/cases/collections_and_structs/container_comprehensions_built.elisa).
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURE="$ROOT/test/parity/fixtures/container_comprehensions/refused.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/container-comprehensions.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "container comprehensions smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

cat >"$WORK/refused.expected" <<'TEXT'
refused.elisa:15:5-11: variable "values" expects darray[u32], got set[int]
refused.elisa:19:5-11: variable "values" expects darray[u32], got dict[int, int]
refused.elisa:23:5-11: return type expects darray[u32], got set[int]
refused.elisa:26:5-6: return type expects darray[u32], got set[int]
refused.elisa:30:5-11: cannot assign set[int] to darray[u32]
refused.elisa:35:30-31: argument 1 to "Shapes.total" expects darray[u32], got set[int]
refused.elisa:39:52-53: struct literal field "items" expects darray[u32], got set[int]
refused.elisa:43:5-11: variable "values" expects set[u32], got darray[int]
refused.elisa:47:5-11: variable "values" expects set[u32], got dict[int, int]
refused.elisa:51:5-11: variable "values" expects dict[u32, u32], got darray[int]
refused.elisa:55:5-11: variable "values" expects dict[u32, u32], got set[int]
refused.elisa:60:5-11: variable "values" expects darray[u32], got set[u32]
refused.elisa:64:5-11: variable "values" expects darray[u64], got set[int]
TEXT

for compiler in stage0 stage1; do
    if [[ "$compiler" == stage0 ]]; then
        status=0
        ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit obj -O0 -o "$WORK/refused.o" "$FIXTURE" >"$WORK/refused.$compiler.log" 2>&1 || status=$?
    else
        status=0
        "$STAGE1" -emit obj -O0 -o "$WORK/refused.o" "$FIXTURE" >"$WORK/refused.$compiler.log" 2>&1 || status=$?
    fi
    [[ "$status" != 0 ]] || fail "$compiler accepted a comprehension given to a container it does not build"
    grep -v 'warning:' "$WORK/refused.$compiler.log" | grep -o 'refused\.elisa:.*' | LC_ALL=C sort >"$WORK/refused.$compiler.errors" || true
    cmp -s "$WORK/refused.$compiler.errors" "$WORK/refused.expected" || {
        diff "$WORK/refused.expected" "$WORK/refused.$compiler.errors" >&2 || true
        fail "$compiler does not refuse each comprehension in the expected words"
    }
done
echo "  both compilers refuse each comprehension given to a container it does not build, in the same words"
echo "container comprehensions smoke OK"
