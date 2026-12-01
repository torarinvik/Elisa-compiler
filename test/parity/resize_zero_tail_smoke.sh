#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# `xs.resize(n)` zeroes every element it adds, at every optimization level: scalar
# elements through one memset after a single growth, others by pushing their zero.
# A shrink followed by a grow must not bring the dropped elements back. stage0 leaves
# a tail of plain numbers as the memory was, so the differential suite cannot hold
# this; test/differential/cases/resize_growth.elisa holds the count and capacity.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/resize-zero-tail.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for level in -O0 -O2; do
    bash "$ROOT/scripts/elisac_stage1.sh" "$level" -o "$WORK/probe.o" "$ROOT/test/repro/resize_zero_tail.elisa" >"$WORK/compile.log" 2>&1 \
        || { echo "resize zero tail smoke FAIL: $level compile" >&2; cat "$WORK/compile.log" >&2; exit 1; }
    clang $ELISA_LINK_EXE_FLAGS -o "$WORK/probe" "$WORK/probe.o" "$ROOT/build/runtime/elisacore_runtime.o"
    status=0
    "$WORK/probe" || status=$?
    [[ "$status" -eq 0 ]] || { echo "resize zero tail smoke FAIL: $level exit=$status" >&2; exit 1; }
done
echo "resize zero tail smoke OK"
