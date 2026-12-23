#!/usr/bin/env bash
# On Linux a Python module that calls a function which no object, library or Python itself
# defines is refused when it is built, with the name of the function, instead of failing at
# import. What Python defines may stay open. A caller who knows better can say so with a
# linker flag of their own. (macOS looks every name up at import.)
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
if [[ "$ELISA_HOST_OS" != Linux ]]; then
    echo "pymodule missing library smoke SKIP (Linux only)"
    exit 0
fi
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-missing-library.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "pymodule missing library smoke FAIL: $1" >&2; exit 1; }

cat >"$WORK/caller.elisa" <<'ELISA'
extern first_missing(value: i64) -> i64
extern second_missing(value: i64) -> i64

def called(value: i64) -> i64:
    first_missing(value) + second_missing(value) + first_missing(1)

export pymodule caller:
    fn called = called
ELISA
printf 'long first_missing(long value) { return value; }\nlong second_missing(long value) { return 10 * value; }\n' >"$WORK/both.c"
"${ELISA_CLANG:-clang}" -c -fPIC -o "$WORK/both.o" "$WORK/both.c"

build() { bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so "$@" -o "$WORK/caller.so" "$WORK/caller.elisa" >"$WORK/log" 2>&1; }

for linker in "" "-fuse-ld=lld"; do
    [[ -z "$linker" || -n "$(command -v ld.lld)" ]] || continue
    ! ELISA_STAGE1_LINK="$linker" build || fail "the module was built without the functions ($linker)"
    grep -q 'first_missing second_missing$' "$WORK/log" || { cat "$WORK/log" >&2; fail "the message does not name both functions once ($linker)"; }
    ! grep -q 'Py[A-Z_]' "$WORK/log" || { cat "$WORK/log" >&2; fail "the message names functions of Python ($linker)"; }
    [[ ! -e "$WORK/caller.so" ]] || fail "the module was left behind ($linker)"
done
build -link "$WORK/both.o" || { cat "$WORK/log" >&2; fail "the module does not build with the functions"; }
PYTHONPATH="$WORK" python3 -c 'import caller; assert caller.called(3) == 34' || fail "the module does not call the functions"
echo "pymodule missing library smoke OK"
