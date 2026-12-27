#!/usr/bin/env bash
# `region NAME(BYTES):` takes a first block of that many bytes, and in a loop it takes it once.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/assertions.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/once.elisa" <<'ELISA'
include "std:collections.elisa"
def main() -> i32:
    region own(4097):
        values: darray[i64] = [1, 2, 3]
        return 0 if values.count == 3 else 1
ELISA
"$STAGE1" -emit llvm -O0 -o "$WORK/once.ll" "$WORK/once.elisa"
# 4097 bytes are 513 words of eight bytes.
grep -q '@new_region_backend(i64 513, ' "$WORK/once.ll"
must_fail grep -q 'region.first.pass' "$WORK/once.ll"

cat > "$WORK/looped.elisa" <<'ELISA'
include "std:collections.elisa"
def main() -> i32:
    total: mutable i64 = 0
    for round in 0.i64()..<20000 |total|:
        region own(65536):
            values: darray[i64] = [round for _ in 0..<20000]
            total <- total + values[19999]
    0 if total == 199990000 else 1
ELISA
"$STAGE1" -emit llvm -O0 -o "$WORK/looped.ll" "$WORK/looped.elisa"
grep -q '^region.first.pass' "$WORK/looped.ll"
grep -q 'arena_reset(ptr %own' "$WORK/looped.ll"
"$STAGE1" -emit exe -O2 -o "$WORK/looped" "$WORK/looped.elisa"
# Every pass writes 160 KB, so a new block for each would need 3 GB.
(ulimit -t 20; "$WORK/looped")
echo "region size smoke: OK"
