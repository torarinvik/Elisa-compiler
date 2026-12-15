#!/usr/bin/env bash
# Validate both acceptance and rejection independently. Agreement alone can
# hide a shared error in parameter substitution.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
check_bound() {
    local name="$1" expected="$2" report
    local file="$work/$name.elisa"
    cat >"$file" <<'ELISA'
# strict
def choose(limit: i64, x: i64) -> i64 where result >= 0 and result < limit:
    assert x >= 0 and x < limit
    return x

def consume(n: i64, index: i64 where index < n) -> i64:
    return index

ELISA
    cat >>"$file"
    "$ELISACORE_BIN" -emit semantic "$file" >/dev/null 2>"$work/errors" || {
        [[ "$expected" == 1 ]] || { cat "$work/errors" >&2; exit 1; }
    }
    report=$("$RPT" <"$file")
    if [[ $(grep -c 'could not be proven statically' "$work/errors" || true) != "$expected" ]] ||
        [[ $(grep -c 'could not be proven statically' <<<"$report" || true) != "$expected" ]] ||
        ! grep -qx 'P 0' <<<"$report" || ! grep -qx "D $expected" <<<"$report"; then
        printf 'Unexpected dependent bound diagnostics for %s\n%s\n' "$name" "$report" >&2
        cat "$work/errors" >&2
        exit 1
    fi
}

check_bound subset 0 <<'ELISA'
def use(n: i64, x: i64) -> i64 where result < n:
    return choose(n, x)
ELISA
check_bound reordered 0 <<'ELISA'
def use(n: i64, x: i64) -> i64 where n > result and 0 <= result:
    return choose(x: x, limit: n)
ELISA
check_bound weaker 0 <<'ELISA'
def use(n: i64, x: i64) -> i64 where result <= n:
    return choose(n, x)
ELISA
check_bound stronger 1 <<'ELISA'
def use(n: i64, x: i64) -> i64 where result > 0:
    return choose(n, x)
ELISA
check_bound wrong_named 1 <<'ELISA'
def use(n: i64, m: i64) -> i64 where result >= 0 and result < n:
    return choose(x: n, limit: m)
ELISA
check_bound unchecked_local 1 <<'ELISA'
def use(n: i64, x: i64) -> i64:
    index: i64 where index < n = x
    return index
ELISA
for bound in n m; do
    expected=0
    if [[ "$bound" == m ]]; then expected=1; fi
    check_bound "argument_$bound" "$expected" <<ELISA
def use(n: i64, m: i64, x: i64) -> i64:
    return consume(n, choose($bound, x))
ELISA
    check_bound "named_argument_$bound" "$expected" <<ELISA
def use(n: i64, m: i64, x: i64) -> i64:
    return consume(index: choose(x: x, limit: $bound), n: n)
ELISA
    check_bound "local_$bound" "$expected" <<ELISA
def use(n: i64, m: i64, x: i64) -> i64:
    index: i64 where index < n = choose($bound, x)
    return index
ELISA
    check_bound "return_$bound" "$expected" <<ELISA
def use(n: i64, m: i64, x: i64) -> i64 where result < n:
    return choose($bound, x)
ELISA
done
check_bound caller_chain 0 <<'ELISA'
def use(n: i64, m: i64 where m <= n, k: i64 where m >= k, x: i64) -> i64:
    return consume(index: choose(k, x), n: n)
ELISA
check_bound long_chain 0 <<'ELISA'
def use(m0: i64, m1: i64 where m1 <= m0, m2: i64 where m2 <= m1, m3: i64 where m3 <= m2, m4: i64 where m4 <= m3, m5: i64 where m5 <= m4, m6: i64 where m6 <= m5, m7: i64 where m7 <= m6, m8: i64 where m8 <= m7, m9: i64 where m9 <= m8, m10: i64 where m10 <= m9, x: i64) -> i64 where result < m0:
    return choose(m10, x)
ELISA
check_bound caller_local 0 <<'ELISA'
def use(n: i64, m: i64 where m <= n, x: i64) -> i64:
    index: i64 where index < n = choose(m, x)
    return index
ELISA
check_bound wrong_direction 1 <<'ELISA'
def use(n: i64, m: i64 where m >= n, x: i64) -> i64 where result < n:
    return choose(m, x)
ELISA
for relation in '<' '<='; do
    expected=0
    if [[ "$relation" == '<=' ]]; then expected=1; fi
    check_bound "inclusive_$expected" "$expected" <<ELISA
def inclusive(limit: i64, x: i64) -> i64 where result <= limit:
    assert x <= limit
    return x
def use(n: i64, m: i64 where m $relation n, x: i64) -> i64 where result < n:
    return inclusive(m, x)
ELISA
    check_bound "lower_$expected" "$expected" <<ELISA
def lower(limit: i64, x: i64) -> i64 where result >= limit:
    assert x >= limit
    return x
def use(n: i64, m: i64 where n $relation m, x: i64) -> i64 where result > n:
    return lower(m, x)
ELISA
done
echo "Dependent where contract checks passed"
