#!/usr/bin/env bash
# A program-wide selective import selects its error-set owner even when another
# module declares an error set with the same leaf name.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
fixture="$REPO_ROOT/test/repro/error_handling/error_unions_in_codegen/backend_bare_variant_visibility.elisa"
report="$("$RPT" < "$fixture")"
if grep -Eq 'L(18|26|47|98) enum "Expected" has no variant "Other"' <<< "$report"; then
    printf 'selected imported error-set variant was rejected:\n%s\n' "$report" >&2
    exit 1
fi
wrong="$(sed 's/raise Expected.Other(37)/raise Expected.Missing(37)/' "$fixture" | "$RPT")"
grep -q 'L18 enum "Expected" has no variant "Missing"' <<< "$wrong" || {
    printf 'unknown imported error-set variant was not rejected:\n%s\n' "$wrong" >&2
    exit 1
}
wildcard_missing="$(sed 's/raise Expected.Other(53)/raise Expected.Missing(53)/' "$fixture" | "$RPT")"
grep -q 'L98 enum "Expected" has no variant "Missing"' <<< "$wildcard_missing" || {
    printf 'unknown wildcard-imported variant was not rejected:\n%s\n' "$wildcard_missing" >&2
    exit 1
}
lexical="$(cat <<'CASE' | "$RPT"
module Outer:
    error E:
        A
    module Child:
        def f() -> i64 error[E]:
            raise E.Missing
module Other:
    public:
        error E:
            Missing
from Other import E
CASE
)"
grep -q 'enum "E" has no variant "Missing"' <<< "$lexical" || {
    printf 'enclosing enum did not outrank imported enum:\n%s\n' "$lexical" >&2
    exit 1
}
wildcard="$(cat <<'CASE' | "$RPT"
module Other:
    public:
        error E:
            OtherTag
module Client:
    module Inner:
        public:
            error E:
                LocalTag
    using Inner
    def f() -> i64 error[E]:
        raise E.LocalTag
from Other import E
CASE
)"
# A selective import outranks a wildcard import wherever each is written
# (docs/language/types_and_control_flow/imports.md): the file-level `from Other import E`
# wins over Client's `using Inner`, so `E.LocalTag` names a tag Other.E lacks.
grep -q 'enum "E" has no variant "LocalTag"' <<< "$wildcard" || {
    printf 'nested wildcard enum outranked a selective import:\n%s\n' "$wildcard" >&2
    exit 1
}
if grep -Eq 'L(36|47|58) raise cannot propagate' <<< "$report"; then
    printf 'error-set alias rejected its resolved family:\n%s\n' "$report" >&2
    exit 1
fi
wrong_alias="$(sed 's/raise SetProvider::Expected.Other(97)/raise Fault.BareTag(97)/' "$fixture" | "$RPT")"
grep -q 'L36 raise cannot propagate tag "Fault.BareTag"' <<< "$wrong_alias" || {
    printf 'error-set alias accepted an unrelated family:\n%s\n' "$wrong_alias" >&2
    exit 1
}
wrong_imported_alias="$(sed 's/raise Expected.Other(107)/raise Fault.BareTag(107)/' "$fixture" | "$RPT")"
grep -q 'L47 raise cannot propagate tag "Fault.BareTag"' <<< "$wrong_imported_alias" || {
    printf 'alias through an import accepted an unrelated family:\n%s\n' "$wrong_imported_alias" >&2
    exit 1
}
grep -q '^D 0$' <<< "$report" || {
    printf 'valid imported/qualified error families produced diagnostics:\n%s\n' "$report" >&2
    exit 1
}
wrong_qualified="$(sed 's/raise SetProvider::Expected.Other(109) if fail/raise OtherTags.Expected(109) if fail/' "$fixture" | "$RPT")"
grep -q 'L126 raise cannot propagate tag "OtherTags.Expected"' <<< "$wrong_qualified" || {
    printf 'qualified error-set alias accepted an unrelated family:\n%s\n' "$wrong_qualified" >&2
    exit 1
}
echo 'imported error variant owner smoke OK'
