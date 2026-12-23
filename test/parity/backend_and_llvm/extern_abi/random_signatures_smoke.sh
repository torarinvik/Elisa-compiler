#!/usr/bin/env bash
# Every value that passes between Elisa and C arrives as it was sent, in arguments and in
# results. random_signatures.py writes programs with random signatures of structs by value,
# integers, floating point numbers and views, in which each side calls the other; clang
# compiles the C half, so its reading of the platform's rules is the measure.
#
# ELISA_ABI_SIGNATURES (600) is the number of signatures, ELISA_ABI_SEED (1) selects others.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
GENERATOR="$ROOT/test/parity/backend_and_llvm/extern_abi/random_signatures.py"
SIGNATURES="${ELISA_ABI_SIGNATURES:-600}"
SEED="${ELISA_ABI_SEED:-1}"
EACH=100
CLANG="${ELISA_CLANG:-clang}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-random-signatures.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "random signatures smoke FAIL: $1" >&2; exit 1; }

for ((first = 0; first < SIGNATURES; first += EACH)); do
    program="$WORK/$first"
    mkdir -p "$program"
    python3 "$GENERATOR" "$program" "$SEED" "$first" "$EACH"
    # Optimised C leaves what it does not need to in the registers.
    "$CLANG" -O2 -w -c -o "$program/calls.o" "$program/calls.c"
    for level in -O0 -O2; do
        bash "$ROOT/scripts/elisac_stage1.sh" -emit exe "$level" -link "$program/calls.o" \
            -o "$program/calls$level" "$program/calls.elisa" >"$program/build.log" 2>&1 || {
            grep -v 'warning:' "$program/build.log" | head -20 >&2
            fail "signatures from $first with seed $SEED do not compile at $level"
        }
        status=0
        "$program/calls$level" >"$program/run.log" 2>&1 || status=$?
        [[ "$status" == 0 ]] || {
            head -40 "$program/run.log" >&2
            fail "signatures from $first with seed $SEED at $level: status $status"
        }
    done
done
echo "random signatures smoke OK: $SIGNATURES signatures with seed $SEED"
