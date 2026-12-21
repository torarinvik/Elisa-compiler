#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Builtin scalar casts (`row.u32()` on a range-loop counter, `last_row.usize()` on a
# `dict.get(...) is last_row` binder) are values, not calls that may return a caller
# reference, when no function or method in the unit shares the cast's name. The
# holder-view store check used to reject the stores as region escapes.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
FIXTURE="$ROOT/test/repro/string_views/relocation_and_region_ties/holder_cast_of_loop_counter.elisa"

ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -o "$WORK/cast" "$FIXTURE"
status=0
"$WORK/cast" || status=$?
[ "$status" -eq 3 ] || { echo "holder cast scalar smoke FAIL: exited $status, expected 3" >&2; exit 1; }

# A helper may copy a scalar from a local array, or store what it computes from
# such scalars, but forwarding its slice into a caller-owned field would outlive
# the array.
cat >"$WORK/copy.elisa" <<'ELISA'
struct Holder:
    values: mutable view[i64]
    total: mutable i64

def store(holder: mutable Holder&, values: view[i64]) -> void can[Abort.Panic]:
    holder.values[0] <- values[0]
    holder.total <- holder.total + -values[1] * 2

def differs(holder: mutable Holder&, values: view[i64]) -> bool can[Abort.Panic]:
    any i in 0..<values.len where holder.values[i] != values[i]

def forward(holder: mutable Holder&, values: view[i64]) -> void can[Abort.Panic]:
    return if not differs(holder, values)
    store(holder, values) can Abort.Panic

def fill(holder: mutable Holder&) -> void can[Abort.Panic]:
    local: i64[2] = [7, 8]
    forward(holder, local[:]) can Abort.Panic

def main() -> i32 can[Abort.Panic]:
    data: mutable i64[2] = []
    total: i64 = |data|
        holder: mutable Holder = Holder{values: data[:], total: 20}
        fill(&holder) can Abort.Panic
        holder.total
    0 if data[0] == 7 and data[1] == 0 and total == 4 else 1
ELISA
driver="$ROOT/scripts/elisac_stage1.sh"
export ELISA_STAGE1_BIN="$STAGE1"
bash "$driver" -emit exe -o "$WORK/copy" "$WORK/copy.elisa"
"$WORK/copy"
sed -e 's/values: mutable view/mutable values: view/' \
    -e 's/holder.values\[0\] <- values\[0\]/holder.values <- values/' \
    "$WORK/copy.elisa" >"$WORK/retain.elisa"
if bash "$driver" -emit obj -o "$WORK/retain.o" "$WORK/retain.elisa" >"$WORK/log" 2>&1; then
    echo "holder retained a view of a local array" >&2
    exit 1
fi
grep -F 'store into longer-lived storage through argument 1' "$WORK/log" || { cat "$WORK/log" >&2; exit 1; }

# A query that only compares stores nothing, but one that calls a storing helper
# still stores what the helper does.
sed -e 's/values: mutable view/mutable values: view/' \
    -e 's/where holder.values\[i\] != values\[i\]/where kept(holder, values)/' \
    -e 's/^def differs/def kept(holder: mutable Holder\&, values: view[i64]) -> bool:\
    holder.values <- values\
    true\
\
def differs/' \
    "$WORK/copy.elisa" >"$WORK/query.elisa"
if bash "$driver" -emit obj -o "$WORK/query.o" "$WORK/query.elisa" >"$WORK/log" 2>&1; then
    echo "a query's helper retained a view of a local array" >&2
    exit 1
fi
grep -F 'store into longer-lived storage through argument 1' "$WORK/log" || { cat "$WORK/log" >&2; exit 1; }

echo "holder cast scalar smoke OK"
