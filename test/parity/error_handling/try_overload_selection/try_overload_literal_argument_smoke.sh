#!/usr/bin/env bash
# A literal argument chooses the overload a `try` calls: Stage1 refuses the `try` at the
# place Stage0 does when that overload cannot fail, and stays silent when none is chosen.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
STAGE1="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}"
bash "$REPO_ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN"
bash "$REPO_ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
FIXTURE="$REPO_ROOT/test/repro/error_handling/try_overloads/try_overload_literal_argument.elisa"

# Every located diagnostic as `LINE:COLUMNS MESSAGE`. Stage0 adds the type it found.
diagnostic_rows() {
    sed -E -n 's#^.*\.elisa:([0-9]+:[0-9]+-[0-9]+): (.*)$#\1 \2#p' | sed -E 's/, got .*$//' | LC_ALL=C sort -n
}

stage0_rows="$("$ELISACORE_BIN" -emit semantic "$FIXTURE" 2>&1 | diagnostic_rows || true)"
stage1_rows="$("$STAGE1" -emit llvm -o /dev/null "$FIXTURE" 2>&1 | diagnostic_rows || true)"
# The expected rows point at the `try` of every refused function.
expected_rows="$(awk '
    /^ *def / { refused = /def refused_/; other = /def other_errors/ }
    /return try / && (refused || other) {
        column = index($0, "try ")
        message = refused ? "try requires a fallible expression" : "cannot propagate Outer from a function returning Other"
        printf "%d:%d-%d %s\n", NR, column, column + 3, message
    }' "$FIXTURE")"

[[ "$stage0_rows" == "$expected_rows" ]] || { printf 'Stage0 diagnostics changed:\n%s\n' "$stage0_rows" >&2; exit 1; }
[[ "$stage1_rows" == "$expected_rows" ]] || { printf 'Stage1 diagnostics differ from Stage0:\n%s\n' "$stage1_rows" >&2; exit 1; }
echo "try overload literal argument OK"
