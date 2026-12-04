#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

bad=$(printf 'def work(value: i64) -> i64:\n    return value + 1\ndef bad() -> void:\n    _ = submit work(7)\n' | "$RPT")
grep -Fq 'submit requires an active pool scope' <<< "$bad" || { echo "submit outside pool accepted: $bad" >&2; exit 1; }

good=$(printf 'def work(value: i64) -> i64:\n    return value + 1\ndef ok() -> void:\n    pool workers(1):\n        _ = submit work(7)\n' | "$RPT")
grep -Fq 'P 0' <<< "$good" || { echo "submit inside pool rejected: $good" >&2; exit 1; }

same_line_bad_pool=$(printf 'def work(value: i64) -> i64:\n    return value + 1\ndef check() -> void:\n    not_pool: i64 = 1\n    pool workers(1):\n        pair = (submit[workers] work(7), submit[not_pool] work(8))\n' | "$RPT")
grep -qx 'P 0' <<< "$same_line_bad_pool" || { echo "same-line submit selector parse failed: $same_line_bad_pool" >&2; exit 1; }
grep -qx 'D 1' <<< "$same_line_bad_pool" || { echo "same-line non-pool selector was not rejected independently: $same_line_bad_pool" >&2; exit 1; }
grep -Fq 'not_pool' <<< "$same_line_bad_pool" || { echo "same-line diagnostic did not identify the invalid pool: $same_line_bad_pool" >&2; exit 1; }

echo "submit scope smoke OK: pool scope and per-submit selector validation"
