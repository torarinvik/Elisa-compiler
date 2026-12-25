#!/usr/bin/env bash
# `node Tree.Member(...)` and `node[owner] Tree.Member(...)` are refused by name. The programs that have
# a variable named `node` are in test/fixtures/backend/lowered_bodies/names_and_places.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for allocation in 'node Tree.Leaf(value)' 'node[owner] Tree.Leaf(value)' 'node[owner = owner] Trees::Tree.Leaf(value)' 'node Trees::Tree.Leaf(value)'; do
    printf 'def made(owner: i64, value: i64) -> i64:\n    return %s\n' "$allocation" > "$WORK/allocation.elisa"
    if "$STAGE1" -emit check "$WORK/allocation.elisa" > "$WORK/said" 2>&1; then
        echo "removed node allocation FAIL: accepted: $allocation" >&2; exit 1
    fi
    grep -qF '`node[...] Tree.Member(...)` has been removed' "$WORK/said" || {
        echo "removed node allocation FAIL: not refused by name: $allocation" >&2; cat "$WORK/said" >&2; exit 1; }
done
echo 'removed node allocation smoke OK'
