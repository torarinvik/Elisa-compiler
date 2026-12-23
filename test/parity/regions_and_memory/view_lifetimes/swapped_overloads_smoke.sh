#!/usr/bin/env bash
# Two functions of one name that take the same arguments in opposite orders, one through the other.
# What each hands back is found in rounds, and the rounds must end: the answers of these two trade
# places in every round. The view that they give still ends when the array it lies in grows.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
SECONDS_ALLOWED=120
WORK="$(mktemp -d "${TMPDIR:-/tmp}/swapped-overloads.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT INT TERM HUP
fail() { echo "swapped overloads smoke FAIL: $1" >&2; [[ ! -f "$WORK/log" ]] || cat "$WORK/log" >&2; exit 1; }
[[ -x "$STAGE1" ]] || fail "stage1 unavailable at $STAGE1"

cat > "$WORK/ended.elisa" <<'ELISA'
struct Names:
    texts: mutable darray[sview]

struct NameId:
    place: usize

def text(names: Names&, id: NameId) -> sview can[Abort.Panic]:
    names.texts[id.place]

def text(id: NameId, names: Names&) -> sview can[Abort.Panic]:
    names.text(id)

def part[@r](names: Names& @r, id: NameId) -> view[sview] @r can[Abort.Panic]:
    names.texts[id.place:]

def part[@r](id: NameId, names: Names& @r) -> view[sview] @r can[Abort.Panic]:
    names.part(id)
ELISA
{
    cat "$WORK/ended.elisa"
    cat <<'ELISA'

def used_after_growth(names: mutable Names&, id: NameId) -> sview:
    can Memory.Allocate, Abort.Panic:
        found: view[sview] = part(names, id)
        names.texts.push("last")
        return found[0]
ELISA
} > "$WORK/grown.elisa"

# Checks PROGRAM. `alarm` ends a check that does not end by itself, on hosts without `timeout` too.
checked() {
    status=0
    perl -e 'alarm shift; exec @ARGV or exit 127' "$SECONDS_ALLOWED" "$STAGE1" -emit check "$WORK/$1.elisa" > "$WORK/log" 2>&1 || status=$?
    [[ "$status" != 142 ]] || fail "$1.elisa was not checked in $SECONDS_ALLOWED seconds"
}
checked ended
[[ "$status" == 0 ]] || fail "ended.elisa was refused with exit $status"
checked grown
[[ "$status" != 0 ]] && grep -q 'grown.elisa:23:.*view "found" cannot be used' "$WORK/log" || fail "a view was used after its array grew (exit $status)"
echo "swapped overloads smoke OK: the rounds end, and the view ends with its storage"
