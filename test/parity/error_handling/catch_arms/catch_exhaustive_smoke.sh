#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
export REPO_ROOT
export ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

prefix=$'error FileError:\n    NotFound\n    Busy\nextern read_value(flag: bool) -> i64 error[FileError]\ndef load(flag: bool) -> i64:\n    return catch read_value(flag):\n        value:\n            value\n'

missing=$(printf '%s%s' "$prefix" $'        NotFound:\n            1\n' | "$RPT")
# Older stage0 products quoted the family and bare missing variant.  The current
# diagnostic contract prints the fully-qualified names without quotes.  Accept
# both spellings while keeping the semantic assertion exact: this case must
# report the one missing FileError.Busy arm.
grep -Eq 'non-exhaustive catch over ("FileError"|FileError); missing (error "Busy"|FileError\.Busy)' <<< "$missing"

complete=$(printf '%s%s' "$prefix" $'        NotFound:\n            1\n        Busy:\n            2\n' | "$RPT")
grep -q '^D 0$' <<< "$complete"

qualified=$(printf '%s%s' "$prefix" $'        FileError.NotFound:\n            1\n        FileError.Busy:\n            2\n' | "$RPT")
grep -q '^D 0$' <<< "$qualified"

fallback=$(printf '%s%s' "$prefix" $'        error e:\n            0\n' | "$RPT")
grep -q '^D 0$' <<< "$fallback"

# A stored error union: its errors come from the type it is declared with.
stored_prefix=$'error FileError:\n    NotFound\n    Busy\nstruct Holder:\n    item: i64 error[FileError]\n    many: darray[i64 error[FileError]]\n'
arms=$'        value:\n            value\n        FileError.NotFound:\n            1\n'
for body in \
    $'def load(many: darray[i64 error[FileError]]) -> i64:\n    return catch many[0]:\n' \
    $'def load(holder: Holder) -> i64:\n    return catch holder.item:\n' \
    $'def load(holder: Holder) -> i64:\n    many = holder.many\n    return catch many[0]:\n'; do
    missing_stored=$(printf '%s%s%s' "$stored_prefix" "$body" "$arms" | "$RPT")
    grep -Eq 'non-exhaustive catch over ("FileError"|FileError); missing (error "Busy"|FileError\.Busy)' <<< "$missing_stored"
    complete_stored=$(printf '%s%s%s%s' "$stored_prefix" "$body" "$arms" $'        FileError.Busy:\n            2\n' | "$RPT")
    grep -q '^D 0$' <<< "$complete_stored"
done

echo "catch exhaustiveness smoke OK" >&2
