#!/usr/bin/env bash
# What a call or an operator does to a value given to it: moves inside expressions, writes to
# storage that the caller or another local still holds, the permissions an operator needs, and
# `clone()` on a struct.
# Each fixture's findings must equal the `.expected` file beside it. Stage0 has none of these
# rules, so this test is Stage1-only.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
FIXTURES="$REPO_ROOT/test/fixtures"

for fixture in ownership/value_moves/moves_in_expressions ownership/value_moves/shared_storage \
    ownership/value_moves/shared_copies ownership/value_moves/updates_of_shared_copies \
    ownership/value_moves/ways_of_sharing ownership/value_moves/lent_to_functions \
    ownership/value_moves/clone_method \
    effects/operator_calls; do
    found="$("$RPT" < "$FIXTURES/$fixture.elisa" | grep '^  L' || true)"
    if [[ "$found" != "$(cat "$FIXTURES/$fixture.expected")" ]]; then
        echo "value moves smoke FAILED: $fixture" >&2
        diff "$FIXTURES/$fixture.expected" <(printf '%s\n' "$found") >&2 || true
        exit 1
    fi
done
echo "value moves smoke OK"
