#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

fixture="$REPO_ROOT/test/fixtures/diagnostics/storage_dependencies/owned_returns/storage_owned_return_module_scope.pos.elisa"
expected='view "source" cannot be used: storage dependency facts were invalidated by mutable borrow of doc by Tracks.grow'

qualified="$(sed 's/= read(doc, /= Tracks::read(doc, /' "$fixture")"
extension="$(sed '/^        def grow(doc:/i\
extend Tracks:\
    public:
' <<< "$qualified")"
# Counts the report's error rows. Warnings are left out: the fixture's loop also draws the
# counting-loop reserve warning, as it does from stage0.
error_rows() { grep -E '^  L[0-9]+ ' <<< "$1" | grep -vc '^  L[0-9]* warning:' || true; }
named="$(sed 's/Tracks::read(doc, 0, component)/Tracks::read(component: component, doc: doc, slot: 0)/' <<< "$qualified")"
for program in "$qualified" "$extension" "$named"; do
    report="$("$RPT" <<< "$program")"
    grep -Fxq 'P 0' <<< "$report"
    [ "$(error_rows "$report")" = 1 ]
    grep -Fq "$expected" <<< "$report"
done

for program in "$qualified" "$named"; do
    live="$(sed 's/changed <- changed + grow(doc, cleaned)/changed <- changed + 1/' <<< "$program")"
    report="$("$RPT" <<< "$live")"
    grep -Fxq 'P 0' <<< "$report"
    [ "$(error_rows "$report")" = 0 ]
done
printf 'qualified storage view origin smoke OK\n'
