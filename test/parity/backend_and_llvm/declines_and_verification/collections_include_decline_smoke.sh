#!/usr/bin/env bash
# A map method or `get ... else` in a unit without the standard collections module is
# refused and says which include is missing, in place of naming the expression's kind.
# With the include the same functions compile.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/collections-decline.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "collections include decline smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

cat >"$WORK/counts.elisa" <<'ELISA'
def read(classes: dict[i64, i64], key: i64) -> i64 can[Abort.Panic]:
    get classes[key] else 0

def counted(key: i64) -> i64 can[Memory.Allocate, Abort.Panic]:
    classes: mutable dict[i64, i64] = {}
    classes <- classes.put(key, 5)
    read(classes, key)
ELISA

if "$STAGE1" -emit obj -o "$WORK/missing.o" "$WORK/counts.elisa" >"$WORK/missing.log" 2>&1; then
    fail "map methods compiled without the collections module"
fi
reason='map or set method whose helper is not declared; add `include "std:collections.elisa"`)'
for function in "read@2" "counted@6"; do
    grep -Fq "$function ($reason" "$WORK/missing.log" || {
        cat "$WORK/missing.log" >&2
        fail "$function did not name the missing include"
    }
done

{ printf 'include "std:collections.elisa"\n'; cat "$WORK/counts.elisa"; } >"$WORK/with_include.elisa"
"$STAGE1" -emit obj -o "$WORK/with_include.o" "$WORK/with_include.elisa" >"$WORK/with_include.log" 2>&1 || {
    cat "$WORK/with_include.log" >&2
    fail "map methods with the collections module included did not compile"
}
echo "collections include decline smoke OK"
