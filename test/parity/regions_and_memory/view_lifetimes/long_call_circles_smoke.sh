#!/usr/bin/env bash
# Functions that call each other in a circle too long to be followed. What such a function keeps and
# gives is assumed, and an assumption alone refuses nothing: a name that goes through the circle
# may be returned and kept. A circle that is followed is still judged by what it does.
#
# Usage: test/parity/regions_and_memory/view_lifetimes/long_call_circles_smoke.sh
#        (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/long-call-circles.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "long call circles smoke FAIL: $1" >&2; exit 1; }

# A circle of COUNT functions, each of which hands NAME to the next one.
circle() {
  local count="$1" step
  cat <<'PROGRAM'
include "std:elisacore_runtime_prelude.elisa"

struct Found:
    name: sview
    sizes: mutable darray[i64]

struct Seen:
    names: mutable darray[sview]

PROGRAM
  for ((step = 0; step < count; step++)); do
    cat <<PROGRAM
def step_$step(seen: mutable Seen&, name: sview, left: i64) -> Found can[Memory.Allocate, Abort.Panic]:
    if left == 0:
        return Found{name: name, sizes: [$step]}
    step_$(((step + 1) % count))(seen, name, left - 1)

PROGRAM
  done
}

{
  circle 80
  cat <<'PROGRAM'
def asked(seen: mutable Seen&, name: sview, count: i64) -> sview can[Memory.Allocate, Abort.Panic]:
    found: Found = step_0(seen, name, count)
    found.name

def kept(seen: mutable Seen&, name: sview, count: i64) -> void can[Memory.Allocate, Abort.Panic]:
    found: Found = step_0(seen, name, count)
    seen.names.push(found.name)

def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        seen: mutable Seen = Seen{names: []}
        kept(&seen, "abc", 100)
        0 if asked(&seen, "abcd", 100).len == 4 and seen.names[0].len == 3 else 1
PROGRAM
} > "$work/long.elisa"
for level in -O0 -O2; do
  "$ELISAC" "$level" -emit exe -o "$work/long" "$work/long.elisa" > "$work/log" 2>&1 ||
    { grep -v warning "$work/log" >&2; fail "the long circle does not build at $level"; }
  status=0; "$work/long" || status=$?
  [ "$status" -eq 0 ] || fail "the long circle exits with $status at $level"
done

{
  circle 5
  cat <<'PROGRAM'
def asked(seen: mutable Seen&, count: i64) -> Found can[Memory.Allocate, Abort.Panic]:
    region local(64):
        letters: darray[u8] @local = [97, 98]
        return step_0(seen, letters[:].sview(), count)

def main() -> i64:
    can Memory.Allocate, Abort.Panic:
        seen: mutable Seen = Seen{names: []}
        asked(&seen, 3).name.len.i64() - 2
PROGRAM
} > "$work/short.elisa"
! "$ELISAC" -emit exe -o "$work/short" "$work/short.elisa" > "$work/log" 2>&1 || fail "a name from a freed region was accepted"
grep -q 'local' "$work/log" || { cat "$work/log" >&2; fail "the short circle is refused for another reason"; }
echo "long call circles smoke PASS"
