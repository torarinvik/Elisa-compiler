#!/usr/bin/env bash
# The check that a call's arguments do not overlap looks at the function the call means: a bare
# name is the caller's own module's function when it has one, and `Module::name` that module's.
# It used to try every function of the name, so First::run was refused for Second::fill.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

report="$("$RPT" <<'ELISA'
module First:
    public:
        def fill(rows: view[f64], other: view[f64], means: mutable view[f64]) -> void:
            means[0] <- rows[0] * other[0]
        def run(rows: view[f64], means: mutable view[f64]) -> void:
            fill(rows, rows, means)
module Second:
    public:
        def fill(rows: view[f64], other: mutable view[f64], means: mutable view[f64]) -> void:
            other[0] <- rows[0]
        def bad(rows: mutable view[f64], means: mutable view[f64]) -> void:
            fill(rows, rows, means)
module Third:
    public:
        def good(rows: mutable view[f64], means: mutable view[f64]) -> void:
            First::fill(rows, rows, means)
        def worse(rows: mutable view[f64], means: mutable view[f64]) -> void:
            Second::fill(rows, rows, means)
ELISA
)"
lines="$(grep 'refers to overlapping memory' <<< "$report" | awk '{print $1}' | tr '\n' ' ')"
[[ "$lines" == "L12 L18 " ]] || { echo "overlap of same-named functions: refused at '$lines', not L12 and L18" >&2; echo "$report" >&2; exit 1; }
echo "overlap of same-named functions smoke OK"
