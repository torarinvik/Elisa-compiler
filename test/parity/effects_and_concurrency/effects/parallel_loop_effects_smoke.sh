#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The body of a `for ... by par:` loop runs as the function both compilers give to the std's
# `for_indices_par`, whose second parameter is `fn(usize) -> i64 can[Abort]`, so the body may
# do nothing beyond Abort. A body that needs Memory, through a call or a `can` block, is
# refused at its `for` in the same words by both compilers
# (test/parity/fixtures/parallel_loop_effects/body_refused.elisa), and a body that needs
# nothing more is accepted by both (body_accepted.elisa). The fixtures include the std, which
# defines `for_indices_par`, so they are compiled from their files.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/parallel_loop_effects"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/parallel-loop-effects.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "parallel loop effects smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

# Compile FIXTURE to an object with COMPILER (stage0 or stage1), writing its diagnostics to
# $WORK/FIXTURE.COMPILER.log.
compile_object() {
    local compiler="$1" fixture="$2"
    local source="$FIXTURES/$fixture.elisa" object="$WORK/$fixture.$compiler.o" log="$WORK/$fixture.$compiler.log"
    if [[ "$compiler" == stage0 ]]; then
        ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit obj -O0 -o "$object" "$source" >"$log" 2>&1
    else
        "$STAGE1" -emit obj -O0 -o "$object" "$source" >"$log" 2>&1
    fi
}

cat >"$WORK/body_refused.expected" <<'EOF'
body_refused.elisa:11:5-8: argument 2 to "for_indices_par" expects fn(usize) -> i64 can[Abort], got fn(usize) -> i64 can[Abort, Memory]
body_refused.elisa:16:5-8: argument 2 to "for_indices_par" expects fn(usize) -> i64 can[Abort], got fn(usize) -> i64 can[Abort, Memory]
EOF

for compiler in stage0 stage1; do
    compile_object "$compiler" body_refused && fail "$compiler accepted a parallel loop body that needs Memory"
    grep -v 'warning:' "$WORK/body_refused.$compiler.log" | grep -o 'body_refused\.elisa:.*' | LC_ALL=C sort >"$WORK/body_refused.$compiler.errors" || true
    cmp -s "$WORK/body_refused.$compiler.errors" "$WORK/body_refused.expected" || {
        diff "$WORK/body_refused.expected" "$WORK/body_refused.$compiler.errors" >&2 || true
        fail "$compiler does not refuse the parallel loop bodies in the expected words"
    }
    compile_object "$compiler" body_accepted || {
        cat "$WORK/body_accepted.$compiler.log" >&2
        fail "$compiler refused a parallel loop body that needs nothing beyond Abort"
    }
done

echo "parallel loop effects smoke OK: both compilers refuse a parallel loop body that needs Memory at its for, in the same words, and accept one that needs nothing beyond Abort"
