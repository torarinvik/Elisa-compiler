#!/usr/bin/env bash
# `-L`, `-l` and `-link` reach the linker of `-emit pymodule-so`, so that an
# extension module can call a library of the caller's.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

printf 'long long tripled(long long value) { return 3 * value; }\n' >"$WORK/tripled.c"
"${CC:-cc}" -c -fPIC -o "$WORK/tripled.o" "$WORK/tripled.c"
ar rcs "$WORK/libtripled.a" "$WORK/tripled.o"

cat >"$WORK/linked.elisa" <<'ELISA'
extern tripled(value: i64) -> i64

def tripled_and_one(value: i64) -> i64:
    tripled(value) + 1

export pymodule linked:
    fn tripled_and_one = tripled_and_one
ELISA

# The first names the library by its folder and name, the second by its file.
built=0
for flags in "-L $WORK -l tripled" "-link $WORK/libtripled.a"; do
    built=$((built + 1))
    mkdir -p "$WORK/$built"
    # shellcheck disable=SC2086
    bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule-so $flags \
        -o "$WORK/$built/linked.so" "$WORK/linked.elisa" >"$WORK/build.log" 2>&1 || {
        cat "$WORK/build.log" >&2
        echo "pymodule link flags smoke FAIL: the extension module did not link with $flags" >&2
        exit 1
    }
    PYTHONPATH="$WORK/$built" python3 -c 'import linked; assert linked.tripled_and_one(5) == 16' || {
        echo "pymodule link flags smoke FAIL: the extension module did not call the library linked with $flags" >&2
        exit 1
    }
done
echo "pymodule link flags smoke OK"
