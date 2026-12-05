#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "$0")/../../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
SOURCE="$ROOT/test/repro/python_modules/enum_lookup/pymodule_inherited_wildcard_precedes_local.elisa"

python3 "$ROOT/test/proofs/driver/pymodule_enum_visibility/check_pymodule_enum_import_precedence.py"
# The inherited and the local wildcard both supply `Mode`, which makes `Mode.High` ambiguous.
# Both the Python module and an ordinary object build refuse it.
for emit_mode in pymodule obj; do
    if bash "$ROOT/scripts/elisac_stage1.sh" -emit "$emit_mode" \
        -o "$WORK/inherited.$emit_mode" "$SOURCE" >"$WORK/inherited.$emit_mode.log" 2>&1; then
        echo "$emit_mode accepted an enum supplied by two wildcard imports" >&2
        exit 1
    fi
    [[ ! -s "$WORK/inherited.$emit_mode" ]] || { echo "$emit_mode refusal left output" >&2; exit 1; }
    grep -Fq 'undefined identifier "Mode"' "$WORK/inherited.$emit_mode.log" || {
        cat "$WORK/inherited.$emit_mode.log" >&2
        exit 1
    }
done

echo "pymodule inherited wildcard ambiguity smoke OK"
