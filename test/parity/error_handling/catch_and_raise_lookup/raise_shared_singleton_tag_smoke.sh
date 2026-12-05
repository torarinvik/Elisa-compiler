#!/usr/bin/env bash
# A tag belongs to its family. docs/62 §4 defines an error set as a set of
# (family, variant) pairs, so FileError.NotFound is not a member of AppError or
# OneTagError even though both spell a NotFound variant. Both the `try` that
# widens FileError into AppError and the `raise` of FileError.NotFound into
# error[OneTagError.NotFound] must be rejected, as Stage0 does.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT="$ROOT"
source "$ROOT/test/parity/shared/build_parse_report.sh"
fixture="$ROOT/test/repro/error_handling/error_union_resolution/raise_shared_singleton_tag.elisa"
report="$("$RPT" < "$fixture")"
grep -q 'L16 cannot propagate FileError from a function returning AppError' <<< "$report" \
    || { printf 'a FileError tag passed into AppError by its variant name:\n%s\n' "$report" >&2; exit 1; }
grep -q 'L19 raise cannot propagate tag "FileError.NotFound"' <<< "$report" \
    || { printf 'FileError.NotFound was raised into OneTagError by its variant name:\n%s\n' "$report" >&2; exit 1; }
cross_family="$ROOT/test/repro/error_handling/error_union_resolution/raise_cross_family_same_variant.elisa"
cross_report="$("$RPT" < "$cross_family")"
[[ "$cross_report" == *$'P 0\nD 1\n'* ]] && grep -q 'L10 raise cannot propagate tag "FileError.NotFound"' <<< "$cross_report" \
    || { printf 'Stage1 raised FileError.NotFound into OneTagError:\n%s\n' "$cross_report" >&2; exit 1; }
if [[ -n "${ELISACORE_BIN:-}" ]]; then
    stage0_report="$("$ELISACORE_BIN" -emit semantic "$cross_family" 2>&1 || true)"
    grep -q ':10:[0-9-]*: raise cannot propagate tag "FileError.NotFound" into OneTagError' <<< "$stage0_report" \
        || { printf 'Stage0 no longer rejects the cross-family raise:\n%s\n' "$stage0_report" >&2; exit 1; }
fi
echo 'shared singleton error tag smoke OK'
