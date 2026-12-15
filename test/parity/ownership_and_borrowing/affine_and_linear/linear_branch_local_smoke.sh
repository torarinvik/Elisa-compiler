#!/usr/bin/env bash
# A linear local declared and consumed inside a branch that returns is consumed: its branch's
# scope ends with it. One left over, used twice or consumed in only one branch is refused.
#
# Usage: test/parity/ownership_and_borrowing/affine_and_linear/linear_branch_local_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/linear-branch.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "linear branch local smoke FAIL: $1" >&2; exit 1; }

# Writes a program whose `main` has the body on standard input.
program() {
  { cat <<'PROGRAM'
linear struct Kept:
    number: i64

def made(number: i64) -> Kept:
    Kept{number: number}

def spent(kept: Kept) -> i64:
    number: i64 = kept.number
    _ = move kept
    number

def main() -> i64:
PROGRAM
    cat; } > "$work/$1.elisa"
}
runs() {
  program "$1"
  local status=0
  "$ELISAC" -emit exe -o "$work/$1" "$work/$1.elisa" > "$work/log" 2>&1 || fail "$1: rejected: $(grep -v warning "$work/log" | head -1)"
  "$work/$1" || status=$?
  [ "$status" -eq 5 ] || fail "$1: exited $status, expected 5"
}
refused() {
  program "$1"
  if "$ELISAC" -emit obj -o "$work/$1.o" "$work/$1.elisa" > "$work/log" 2>&1; then fail "$1: accepted"; fi
  grep -q "linear value \"next\"" "$work/log" || fail "$1: wrong refusal: $(grep -v warning "$work/log" | head -1)"
}

runs returned_from_if <<'BODY'
    if spent(made(1)) == 1:
        next: Kept = made(5)
        last: i64 = spent(move next)
        return last
    0
BODY
runs returned_from_else <<'BODY'
    if spent(made(1)) == 2:
        return 0
    else:
        next: Kept = made(5)
        return spent(move next)
BODY
runs returned_from_match <<'BODY'
    match spent(made(1)):
        1:
            next: Kept = made(5)
            last: i64 = spent(move next)
            return last
        _: pass
    0
BODY
refused left_over <<'BODY'
    if spent(made(1)) == 1:
        next: Kept = made(5)
        return 3
    0
BODY
refused consumed_in_one_branch <<'BODY'
    next: Kept = made(5)
    if spent(made(1)) == 1:
        return spent(move next)
    0
BODY
refused consumed_twice <<'BODY'
    if spent(made(1)) == 1:
        next: Kept = made(5)
        return spent(move next) + spent(move next)
    0
BODY
echo "linear branch local smoke OK: 3 branch locals consumed, 3 misuses refused"
