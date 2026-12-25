#!/usr/bin/env bash
# Comparing a bare global address does not read it through a competing alias, and an address made
# from a constant is no global's.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
fixture="$REPO_ROOT/test/repro/modules_and_visibility/global_authority/global_address_identity.elisa"
report="$("$RPT" < "$fixture")"
if grep -q 'while the caller lends' <<< "$report"; then
    printf 'address identity was treated as a global read:\n%s\n' "$report" >&2
    exit 1
fi
read_report="$(sed '/note(b) if b == &well_known/a\
        note(b) if well_known.n > 0' "$fixture" | "$RPT")"
grep -q 'reads global "well_known" while the caller lends' <<< "$read_report" || {
    printf 'actual global read was not rejected:\n%s\n' "$read_report" >&2
    exit 1
}

# An address made from a constant names no global; one made from a mutable global reads it.
constant="$REPO_ROOT/test/repro/modules_and_visibility/global_authority/constant_address.elisa"
report="$("$RPT" < "$constant")"
if grep -q 'requires can\[Global\]' <<< "$report"; then
    printf 'a constant cast to an address was treated as a global read:\n%s\n' "$report" >&2
    exit 1
fi
read_report="$(sed 's/^const NUMBER/global mutable NUMBER/' "$constant" | "$RPT")"
grep -q 'mutable global read requires can\[Global\]' <<< "$read_report" || {
    printf 'a mutable global cast to an address was not refused:\n%s\n' "$read_report" >&2
    exit 1
}
echo 'global address identity smoke OK'
