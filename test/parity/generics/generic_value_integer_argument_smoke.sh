#!/usr/bin/env bash
# Integer arguments for value parameters: the frontend accepts them and refuses a type in
# their place, and a struct whose only parameter is a value builds and runs on stage1.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
export REPO_ROOT="$ROOT"
source "$ROOT/test/parity/shared/build_parse_report.sh"
fixture="$ROOT/test/repro/structs_and_generics/generic_struct_identity/generic_value_integer_argument.elisa"
valid="$("$RPT" < "$fixture")"
[[ "$valid" == *$'P 0\nD 0'* ]] || { printf 'valid integer generic argument rejected:\n%s\n' "$valid" >&2; exit 1; }
invalid="$(sed 's/first\[i32, 4\]/first[i32, i64]/' "$fixture" | "$RPT")"
[[ "$invalid" != *$'P 0\nD 0'* ]] || { printf 'type name accepted for integer generic argument:\n%s\n' "$invalid" >&2; exit 1; }

single="$ROOT/test/repro/structs_and_generics/generic_struct_identity/generic_value_single_argument.elisa"
work="$(mktemp -d "${TMPDIR:-/tmp}/elisa-generic-value.XXXXXX")"
trap 'rm -rf "$work"' EXIT INT TERM HUP
bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -o "$work/single" "$single" > "$work/build.log" 2>&1 || {
    printf 'single value-parameter struct did not build:\n%s\n' "$(cat "$work/build.log")" >&2
    exit 1
}
status=0
"$work/single" || status=$?
[[ "$status" == 0 ]] || { printf 'single value-parameter struct program exited %s\n' "$status" >&2; exit 1; }
echo 'integer generic argument smoke OK'
