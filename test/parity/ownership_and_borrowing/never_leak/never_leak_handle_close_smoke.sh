#!/usr/bin/env bash
# Closing a thread pool is an in-place call with nothing to hand back: the
# pool holds no workers afterwards. -Wnever-leak=strict must not ask for a
# value-returning form of it, while an ordinary in-place call that drops its
# result is still reported.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/never-leak-handle-close.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "never-leak handle close smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

{
    for unit in elisacore_runtime_concurrency elisacore_runtime_prelude collections elisacore_runtime_strings; do
        printf 'include "std:%s.elisa"\n' "$unit"
    done
    cat <<'ELISA'
def open_and_close(worker_count: usize) -> void:
    can Parallel:
        pool: mutable ThreadPool = pool_new(worker_count)
        pool_shutdown(&pool)

def main() -> i32:
    open_and_close(2)
    0
ELISA
} >"$WORK/close.elisa"

"$STAGE1" -Wnever-leak=strict -emit exe -o "$WORK/close" "$WORK/close.elisa" >"$WORK/close.log" 2>&1 || {
    cat "$WORK/close.log" >&2
    fail "a pool opened and closed in one function did not compile"
}
if grep -q 'value-threading candidate' "$WORK/close.log"; then
    cat "$WORK/close.log" >&2
    fail "closing a thread pool was reported as a value-threading candidate"
fi
"$WORK/close" || fail "the pool did not open and close cleanly"

cat >"$WORK/drop.elisa" <<'ELISA'
struct Tally:
    count: mutable usize

def bump(tally: mutable Tally&) -> void:
    tally.count <- tally.count + 1

def main() -> i32:
    tally: mutable Tally = Tally{count: 0}
    bump(&tally)
    0 if tally.count == 1 else 1
ELISA
"$STAGE1" -Wnever-leak=strict -emit exe -o "$WORK/drop" "$WORK/drop.elisa" >"$WORK/drop.log" 2>&1 || {
    cat "$WORK/drop.log" >&2
    fail "the in-place fixture did not compile"
}
grep -q 'value-threading candidate' "$WORK/drop.log" || {
    cat "$WORK/drop.log" >&2
    fail "an ordinary in-place call that drops its result must still be reported"
}

echo "never-leak handle close smoke OK"
