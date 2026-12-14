#!/usr/bin/env bash
# A helper that returns a container keeps a 64 KiB scratch buffer that provably stays in it,
# so the buffer is freed when the helper returns, and 20000 calls keep peak RSS bounded. One
# fixture builds the buffer with a comprehension; the other also lends an element of it to a
# function called through a pointer whose declared type takes a scalar reference. Before,
# both buffers went to the caller's arena (~1.3 GB peak). A third calls a function that
# changes none of its parameters inside a region, with an argument declared outside it.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
LIMIT_KB="${LOCAL_SCRATCH_RSS_LIMIT_KB:-32768}"
[[ -x "$STAGE1" ]] || { echo "local-scratch bounded smoke: missing stage1 compiler: $STAGE1" >&2; exit 2; }
cd "$ROOT"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-local-scratch.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
for fixture in local_scratch_comprehension_bounded local_scratch_call_as_bounded region_readonly_call_bounded; do
    for opt in 0 2; do
        "$STAGE1" -emit exe "-O$opt" -o "$WORK/p$opt" "$ROOT/test/parity/fixtures/$fixture.elisa" >"$WORK/log" 2>&1 || { cat "$WORK/log" >&2; echo "local-scratch bounded smoke FAIL: $fixture compile O$opt" >&2; exit 1; }
        TFLAG=-l; [[ "$(uname)" == Darwin ]] || TFLAG=-v
        rc=0; /usr/bin/time "$TFLAG" "$WORK/p$opt" 2>"$WORK/time" || rc=$?
        [[ "$rc" -eq 42 ]] || { echo "local-scratch bounded smoke FAIL: $fixture O$opt exit $rc, want 42" >&2; exit 1; }
        if [[ "$(uname)" == Darwin ]]; then
            rss_kb=$(( $(awk '/maximum resident/{print $1}' "$WORK/time") / 1024 ))
        else
            rss_kb=$(awk -F: '/Maximum resident/{gsub(/ /,"",$2); print $2}' "$WORK/time")
        fi
        [[ "$rss_kb" -le "$LIMIT_KB" ]] || { echo "local-scratch bounded smoke FAIL: $fixture O$opt peak RSS ${rss_kb} KB > ${LIMIT_KB} KB" >&2; exit 1; }
    done
done
echo "local-scratch bounded smoke OK"
