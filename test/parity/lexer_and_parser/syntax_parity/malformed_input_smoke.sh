#!/usr/bin/env bash
# A compiler must DIAGNOSE malformed input, never crash on it — see the header of
# test/breadth/malformed_input_fuzz.py for what this found and why nothing else could.
# gate-shards: 8 — the gate runs this sweep as 8 checks of an eighth of the programs each
# (gate_shard in test/breadth/malformed_input_fuzz.py).
set -uo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ] || { echo "malformed_input FAIL: no stage1 binary" >&2; exit 1; }
# Stage1 is checked fresh once before the ~9,000 programs and once after them
# (test/parity/shared/compiler_freshness_bracket.sh); the wrapper compiles between skip
# their own check. Stage0 is not used here.
source "$ROOT/test/parity/shared/compiler_freshness_bracket.sh"
compiler_freshness_bracket_open "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" "" || exit $?
fuzz_status=0
REPO_ROOT="$ROOT" python3 "$ROOT/test/breadth/malformed_input_fuzz.py" || fuzz_status=$?
if ! compiler_freshness_bracket_close; then
    echo "malformed_input INCONCLUSIVE: Stage1 was stale or replaced by the end of the run" >&2
    exit 1
fi
if [ "$fuzz_status" -ne 0 ]; then
    echo "malformed_input FAILED: a compiler run or IR verification failed" >&2
    exit 1
fi
echo "malformed_input OK"
