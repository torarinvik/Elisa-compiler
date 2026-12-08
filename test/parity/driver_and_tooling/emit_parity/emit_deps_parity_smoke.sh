#!/usr/bin/env bash
# `-emit deps` / `-emit deps-json` BYTE PARITY: the resolved include closure (root first,
# pre-order, deduped, absolute paths) must match stage0's exactly — including on the
# compiler's own 111-file include graph, where a traversal-order or dedup difference
# would scramble the list.
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
export ELISA_CORE REPO_ROOT
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/emit_parity_lib.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

# `std:NAME` names a file of each compiler's OWN standard library (see
# docs/language/types_and_control_flow/standard-library-includes.md): Stage0 reads compiler/runtime/elisacore_std, Stage1 its
# vendored elisacore_std, and the runtime drift guard keeps the two copies identical. So a
# Stage0 path into its standard library is compared as the same file in Stage1's.
STAGE0_STD="$(cd -P -- "$ELISA_CORE/compiler/runtime/elisacore_std" 2>/dev/null && pwd)/"
STAGE1_STD="$(cd -P -- "$REPO_ROOT/elisacore_std" && pwd)/"
as_stage1_std() {
    python3 -c 'import sys; data = open(sys.argv[1]).read(); open(sys.argv[1], "w").write(data.replace(sys.argv[2], sys.argv[3]))' "$1" "$STAGE0_STD" "$STAGE1_STD"
}

failed=0
same=0
# gate-shards: 8 — the gate runs this sweep as 8 checks of an eighth of the programs each
# (regression_sweep in test/repro/regression_programs.sh).
source "$REPO_ROOT/test/repro/regression_programs.sh"
regression_sweep "$REPO_ROOT/test/breadth/easm/parsing/easm_lockstep_parse_smoke.elisa"
for src in "${SWEEP_PROGRAMS[@]}"; do
    name="$(basename "$src" .elisa)"
    for mode in deps deps-json; do
        s0 -emit "$mode" "$src" </dev/null > "$WORK/$name.$mode.s0" 2>/dev/null || continue
        as_stage1_std "$WORK/$name.$mode.s0"
        if ! s1 -emit "$mode" -o "$WORK/$name.$mode.s1" "$src" >/dev/null 2>&1; then
            echo "  FAIL $name ($mode): stage1 failed"; failed=$((failed + 1)); continue
        fi
        if cmp -s "$WORK/$name.$mode.s0" "$WORK/$name.$mode.s1"; then
            same=$((same + 1))
        else
            echo "  FAIL $name ($mode): closures differ"
            diff "$WORK/$name.$mode.s0" "$WORK/$name.$mode.s1" | head -4 | sed 's/^/    /'
            failed=$((failed + 1))
        fi
    done
done

if [ "$failed" -gt 0 ]; then
    echo "emit_deps parity FAILED: $failed cases differ"
    exit 1
fi
echo "emit_deps parity OK: $same cases byte-identical to stage0"
