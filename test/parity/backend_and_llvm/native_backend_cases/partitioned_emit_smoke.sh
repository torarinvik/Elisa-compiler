#!/usr/bin/env bash
# Partitioned object emission (ELISA_STAGE1_JOBS > 1) at -O0 and -O1: the merged object must
# keep the `elisa.part.*` bridge symbols, every one of them local and carrying its source name,
# and the program must behave as the serially emitted one does. A merge that fails to localize
# the bridges falls back to a serial re-emit, whose object has no bridge symbols at all, so this
# also catches the fallback.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
[[ -x "$STAGE1" ]] || { echo "partitioned emit smoke: missing stage1 compiler: $STAGE1" >&2; exit 2; }
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

NM="${ELISA_LLVM_NM:-${ELISA_LLVM_BIN_DIR:+$ELISA_LLVM_BIN_DIR/}llvm-nm}"
command -v "$NM" >/dev/null || { echo "partitioned emit smoke: missing $NM" >&2; exit 2; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-partitioned-emit.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

# Enough straight-line work for two partitions (20000 instructions each), in private
# functions that call across the partition boundary.
SOURCE="$WORK/wide.elisa"
{
    echo "module Wide:"
    echo "    private:"
    for f in $(seq 0 59); do
        echo "        def step_$f(x: i64, depth: i64) -> i64:"
        echo "            v: mutable i64 = x"
        for k in $(seq 1 250); do
            echo "            v <- (v * $(( k % 13 + 2 )) + $(( f + k ))) % 1000003"
        done
        echo "            return v if depth == 0"
        echo "            step_$(( (f + 30) % 60 ))(v, depth - 1)"
        echo
    done
    echo "    public:"
    echo "        def run(x: i64) -> i64:"
    echo "            total: mutable i64 = x"
    for f in $(seq 0 59); do
        echo "            total <- total + step_$f(total % 97, 1)"
    done
    echo "            total"
    echo
    echo "def main() -> i64:"
    echo "    Wide::run(7) % 100"
} > "$SOURCE"

for optimization in 0 1; do
    for jobs in 1 2; do
        exe="$WORK/wide-O$optimization-j$jobs"
        ELISA_STAGE1_JOBS="$jobs" "$STAGE1" -emit exe "-O$optimization" -o "$exe" "$SOURCE" >"$exe.log" 2>&1 || {
            echo "partitioned emit smoke: -O$optimization with $jobs job(s) failed to build" >&2
            cat "$exe.log" >&2
            exit 1
        }
        set +e
        "$exe"
        echo "$?" > "$exe.status"
        set -e
    done
    cmp -s "$WORK/wide-O$optimization-j1.status" "$WORK/wide-O$optimization-j2.status" || {
        echo "partitioned emit smoke: -O$optimization exits $(<"$WORK/wide-O$optimization-j2.status") with two jobs, $(<"$WORK/wide-O$optimization-j1.status") with one" >&2
        exit 1
    }

    object="$WORK/wide-O$optimization.o"
    ELISA_STAGE1_JOBS=2 "$STAGE1" -emit obj "-O$optimization" -o "$object" "$SOURCE" >"$object.log" 2>&1 || {
        echo "partitioned emit smoke: -O$optimization object failed to build" >&2
        cat "$object.log" >&2
        exit 1
    }
    "$NM" --defined-only --format=posix "$object" | awk '{ name = $1; sub(/^_/, "", name); if (index(name, "elisa.part.") == 1) print }' > "$object.bridges"
    [[ -s "$object.bridges" ]] || { echo "partitioned emit smoke: -O$optimization object has no bridge symbols; it was not emitted in partitions" >&2; exit 1; }
    awk '$1 ~ /^_?elisa\.part\.[0-9]+\..*step_7$/' "$object.bridges" | grep -q . || {
        echo "partitioned emit smoke: -O$optimization bridge symbols lost their source names:" >&2
        head -5 "$object.bridges" >&2
        exit 1
    }
    if awk '$2 ~ /^[A-Z]$/' "$object.bridges" | grep -q .; then
        echo "partitioned emit smoke: -O$optimization object exports bridge symbols:" >&2
        awk '$2 ~ /^[A-Z]$/' "$object.bridges" >&2
        exit 1
    fi
done
echo "partitioned emit smoke: ok"
