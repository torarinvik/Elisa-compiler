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

# A pool block runs through the concurrency runtime, so a program that checks one must include
# it (docs/language/types_and_control_flow/structured_concurrency.md). The parse reporter reads
# one source from stdin and cannot follow includes; this case goes through the driver.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-submit-scope.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
printf 'include "std:elisacore_runtime_concurrency.elisa"\ninclude "std:elisacore_runtime_prelude.elisa"\ndef work(value: i64) -> i64:\n    return value + 1\ndef check() -> void:\n    not_pool: i64 = 1\n    pool workers(1):\n        pair = (submit[workers] work(7), submit[not_pool] work(8))\n' > "$WORK/same_line_bad_pool.elisa"
same_line_bad_pool=$(env -u ELISACORE_BIN -u ELISA_CORE "${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}" -emit check "$WORK/same_line_bad_pool.elisa" 2>&1 | grep -v 'warning:' | grep -E '\.elisa:[0-9]+' || true)
[[ "$(grep -c . <<< "$same_line_bad_pool")" -eq 1 ]] || { echo "same-line non-pool selector was not rejected independently: $same_line_bad_pool" >&2; exit 1; }
grep -Fq '.elisa:8:' <<< "$same_line_bad_pool" || { echo "same-line diagnostic is not on the submit line: $same_line_bad_pool" >&2; exit 1; }
grep -Fq 'not_pool' <<< "$same_line_bad_pool" || { echo "same-line diagnostic did not identify the invalid pool: $same_line_bad_pool" >&2; exit 1; }

echo "submit scope smoke OK: pool scope and per-submit selector validation"
