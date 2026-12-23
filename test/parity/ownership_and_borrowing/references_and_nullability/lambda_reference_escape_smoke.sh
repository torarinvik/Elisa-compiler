#!/usr/bin/env bash
# A lambda that adds what two references lead to returns a number: nothing escapes, as in Stage0.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/assertions.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
result=$(printf 'struct Holder:\n    value: sview\ndef f() -> void:\n    add = fn(a: i64&, b: i64&) => a + b\n' | "$RPT")
[[ "$result" == $'P 0\nD 0'* ]] || failed_here
printf 'lambda reference escape smoke OK\n'
