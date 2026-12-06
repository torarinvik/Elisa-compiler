#!/usr/bin/env bash
# Compile every import-precedence fixture beside this script with Stage1 (-emit obj), run it,
# and compare its exit code with the "Expected exit code" line in its header. A fixture marked
# "Expected: refused" must be refused: with the message its header quotes after "refused
# with", or else with an ambiguity error
# (docs/language/types_and_control_flow/imports.md).
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "$0")/../../../.." && pwd)
HERE="$ROOT/test/repro/modules_and_visibility/import_precedence"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failures=0
for source in "$HERE"/*.elisa; do
    name=$(basename "$source" .elisa)
    if grep -q '^# Expected: refused' "$source"; then
        if bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$WORK/$name.o" "$source" >"$WORK/$name.log" 2>&1; then
            echo "FAIL $name: accepted, expected a refusal"; failures=$((failures + 1))
            continue
        fi
        expected_message=$(sed -n 's/^# Expected: refused with \(.*\) (docs.*/\1/p' "$source")
        if [[ -n "$expected_message" ]]; then
            grep -Fq "$expected_message" "$WORK/$name.log" || { echo "FAIL $name: refused without: $expected_message"; cat "$WORK/$name.log"; failures=$((failures + 1)); }
        elif ! grep -Eq 'ambiguous|undefined identifier "Mode"' "$WORK/$name.log"; then
            echo "FAIL $name: refused without an ambiguity error"; cat "$WORK/$name.log"; failures=$((failures + 1))
        fi
        continue
    fi
    expected=$(sed -n 's/^# Expected exit code: \([0-9]*\).*/\1/p' "$source")
    if ! bash "$ROOT/scripts/elisac_stage1.sh" -emit obj -o "$WORK/$name.o" "$source" >"$WORK/$name.log" 2>&1 \
        || ! cc "$WORK/$name.o" "$ROOT/build/runtime/elisacore_runtime.o" -o "$WORK/$name" 2>>"$WORK/$name.log"; then
        echo "FAIL $name: refused"; head -3 "$WORK/$name.log"; failures=$((failures + 1)); continue
    fi
    set +e; "$WORK/$name"; actual=$?; set -e
    [[ "$actual" == "$expected" ]] || { echo "FAIL $name: exit $actual, expected $expected"; failures=$((failures + 1)); }
done
[[ $failures == 0 ]] || { echo "import precedence: $failures fixture(s) failed"; exit 1; }
echo "import precedence fixtures OK"
