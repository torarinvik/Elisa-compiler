#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The sequence protocols `Iterable[T]` and `Seq[T]`
# (docs/language/types_and_control_flow/sequence-protocols.md). The programs are in
# test/repro/collections/sequence_protocols:
#
#   length_spellings.elisa                 `len` and `count` on every built-in type with a length
#   open_ended_slices.elisa                `values[start:]`, `values[:end]`, `values[:]`
#   loops_over_each_source.elisa           `for` over every type that satisfies `Iterable[T]`
#   fold_over_each_source.elisa            a fold comprehension over each of them
#   comprehensions_over_each_source.elisa  array, set and dict comprehensions over each of them
#   queries_over_each_source.elisa         `any`, `all` and `count` over each of them
#   scoped_iteration.elisa                 demand, short circuits and cursor cleanup
#   sequence_bounds.elisa                  `Seq[T]` as a bound and as a parameter's type
#   unjoined_struct_loop_rejected.elisa    a struct that joined neither protocol is no loop source
#
# Each accepted program checks its own results: stage1 builds it at -O0 and -O2 and it must
# exit 0. The rejected program must be refused with the loop-source diagnostic.
# The full suite needs Stage1 for Seq and open-ended slices. The scoped
# iteration fixture also runs on Stage0 in test/semantics/check_resumption.sh.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WRAPPER="$ROOT/scripts/elisac_stage1.sh"
PROGRAMS="$ROOT/test/repro/collections/sequence_protocols"
fail() { printf 'sequence protocols smoke FAILED: %s\n' "$1" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-sequence-protocols.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
ulimit -c 0 || true

accepted=0
for source in "$PROGRAMS"/*.elisa; do
    base="$(basename "$source" .elisa)"
    [[ "$base" == *_rejected ]] && continue
    for level in -O0 -O2; do
        bash "$WRAPPER" "$level" -emit exe -o "$WORK/$base" "$source" >"$WORK/$base.log" 2>&1 || fail "stage1 $level cannot build $base: $(grep -v 'warning:' "$WORK/$base.log" | head -5)"
        set +e
        "$WORK/$base"
        status=$?
        set -e
        [[ "$status" -eq 0 ]] || fail "$base ($level) exited $status"
    done
    accepted=$((accepted + 1))
done
[[ "$accepted" -ge 8 ]] || fail "expected at least 8 accepted programs, found $accepted"

rejected="$PROGRAMS/unjoined_struct_loop_rejected.elisa"
if bash "$WRAPPER" -emit exe -o "$WORK/rejected" "$rejected" >"$WORK/rejected.log" 2>&1; then
    fail "stage1 accepted a loop over a struct that joined no sequence protocol"
fi
grep -q 'for loop iterable must be an iterable type' "$WORK/rejected.log" || fail "the rejected loop has the wrong diagnostic: $(grep -v 'warning:' "$WORK/rejected.log" | head -3)"
echo "sequence protocols smoke OK: $accepted programs at -O0 and -O2, 1 rejected"
