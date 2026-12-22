#!/usr/bin/env bash
# A call that changes something inside an `assert` is reported, since optimized builds leave
# the whole assertion out; a call that only reads or builds a value is not. Stage0 has no such
# warning, so this test is Stage1-only.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
FIXTURE="$REPO_ROOT/test/fixtures/contracts/assert_effects/calls_in_asserts"

found="$("$RPT" < "$FIXTURE.elisa" | grep '^  L' || true)"
if [[ "$found" != "$(cat "$FIXTURE.expected")" ]]; then
    echo "assert effects smoke FAILED" >&2
    diff "$FIXTURE.expected" <(printf '%s\n' "$found") >&2 || true
    exit 1
fi
echo "assert effects smoke OK"
