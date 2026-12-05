#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
SOURCE="$ROOT/test/repro/python_modules/module_alias_lookup/pymodule_alias_direct_static_branch_precedence.elisa"

# Each alias below is given two targets in one module, which the alias rules refuse even
# when the second declaration sits in a taken `static if` branch. Elisa-core refuses the same
# three aliases. The Python module must not be produced with either target picked.
if bash "$ROOT/scripts/elisac_stage1.sh" -emit pymodule \
    -o "$WORK/alias_precedence.json" "$SOURCE" >"$WORK/alias_precedence.log" 2>&1; then
    echo "a module alias with two targets was accepted" >&2
    exit 1
fi
# A refused report leaves its `-o` file empty, never a manifest.
[[ ! -s "$WORK/alias_precedence.json" ]] || { echo "rejection left a manifest" >&2; exit 1; }
for expected in \
    'conflicting alias: "Maybe" already aliases module "FirstProvider", cannot also alias "SecondProvider"' \
    'conflicting alias: "BranchPick" already aliases module "OuterBranchProvider", cannot also alias "NestedBranchProvider"' \
    'conflicting alias: "SiblingBranchPick" already aliases module "FirstSiblingBranchProvider", cannot also alias "SecondSiblingBranchProvider"'; do
    grep -Fq "$expected" "$WORK/alias_precedence.log" || {
        cat "$WORK/alias_precedence.log" >&2
        exit 1
    }
done

echo "pymodule conflicting alias rejection OK"
