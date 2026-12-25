#!/usr/bin/env bash
# Integer arguments for value parameters: the frontend accepts them and refuses a type in
# their place, and a struct whose only parameter is a value builds and runs on stage1. So do calls
# that give a constant. A local, a type and a constant that is no whole number are refused there.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
export REPO_ROOT="$ROOT"
source "$ROOT/test/parity/shared/build_parse_report.sh"
fixture="$ROOT/test/repro/structs_and_generics/generic_struct_identity/generic_value_integer_argument.elisa"
valid="$("$RPT" < "$fixture")"
[[ "$valid" == *$'P 0\nD 0'* ]] || { printf 'valid integer generic argument rejected:\n%s\n' "$valid" >&2; exit 1; }
invalid="$(sed 's/first\[i32, 4\]/first[i32, i64]/' "$fixture" | "$RPT")"
[[ "$invalid" != *$'P 0\nD 0'* ]] || { printf 'type name accepted for integer generic argument:\n%s\n' "$invalid" >&2; exit 1; }

work="$(mktemp -d "${TMPDIR:-/tmp}/elisa-generic-value.XXXXXX")"
trap 'rm -rf "$work"' EXIT INT TERM HUP
for program in generic_value_single_argument generic_value_constant_argument; do
    bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -o "$work/program" "$ROOT/test/repro/structs_and_generics/generic_struct_identity/$program.elisa" > "$work/build.log" 2>&1 || {
        printf '%s did not build:\n%s\n' "$program" "$(cat "$work/build.log")" >&2
        exit 1
    }
    status=0
    "$work/program" || status=$?
    [[ "$status" == 0 ]] || { printf '%s exited %s\n' "$program" "$status" >&2; exit 1; }
done

constants="$ROOT/test/repro/structs_and_generics/generic_struct_identity/generic_value_constant_argument.elisa"
for argument in i64 count TEXT; do
    refused="$({ sed 's/return 3 if Windows::length\[FOUR\]/count: usize = 4\n    return 3 if Windows::length['"$argument"']/' "$constants"; printf '\nconst TEXT: sview = "a"\n'; } | "$RPT")"
    [[ "$refused" == *$'P 0\nD 1'* ]] || { printf '%s accepted for a value parameter:\n%s\n' "$argument" "$refused" >&2; exit 1; }
done
echo 'integer generic argument smoke OK'
