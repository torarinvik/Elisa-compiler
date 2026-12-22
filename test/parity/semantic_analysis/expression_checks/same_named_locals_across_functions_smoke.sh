#!/usr/bin/env bash
# A check that runs after name resolution judges a local by its own function's declaration.
# The table it looks in held the last function's locals, so `state` in Hash::digest was taken
# for the f64 array of the same name in `rows` and its shift was refused.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

accepted="$("$RPT" <<'ELISA'
module Hash:
    public:
        def digest(seed: u32) -> u8[4]:
            state: u32[2] = [seed, seed]
            for index in 0..<4 |bytes: mutable u8[4] = []| -> bytes:
                bytes[index] <- ((state[index / 4] >> 3) & 255).u8()
module Rows:
    public:
        effect Destination:
            def accept(start: usize) -> void
        handler static Online(width: usize) for Destination:
            def accept(start: usize) -> void:
                pass
def accumulate(stream: view[u32]) -> void:
    can Rows::Destination with Rows::Online(1):
        rows(stream)
def rows(stream: view[u32]) -> void can[Rows::Destination]:
    state: mutable f64[4] = []
    state[0] <- 1.0
    Rows::Destination.accept(1)
def main() -> i32:
    0
ELISA
)"
if grep -q 'integral operands' <<< "$accepted"; then
  echo "same-named locals: an integer shift was refused" >&2; echo "$accepted" >&2; exit 1
fi

# The same table makes a real mistake visible in every function, not only in the last one.
refused="$("$RPT" <<'ELISA'
def wrong(seed: f64) -> i32:
    state: f64[2] = [seed, seed]
    state[1] >> 3
    1
def right(seed: u32) -> u32:
    state: u32[2] = [seed, seed]
    state[1] >> 3
ELISA
)"
lines="$(grep 'integral operands' <<< "$refused" | awk '{print $1}' | tr '\n' ' ')"
[[ "$lines" == "L3 " ]] || { echo "same-named locals: refused at '$lines', not L3" >&2; echo "$refused" >&2; exit 1; }
echo "same-named locals across functions smoke OK"
