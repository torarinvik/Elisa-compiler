#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Which value a name means: a generic parameter hides every constant and global of its name, a
# qualified name is the module's own, and a bare one is the nearest declaration or an import,
# whether that is a constant or a type.
# Each program checks itself and names the first wrong value by its exit code. Stage0 refuses
# the first two (it compares array lengths by the parameter's name), so only Stage1 builds them.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SOURCES="$ROOT/test/repro/modules_and_visibility/value_names"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
[[ -x "$STAGE1" ]] || { echo "value names smoke FAIL: no stage1" >&2; exit 1; }
[[ -f "$RUNTIME" ]] || { echo "value names smoke FAIL: no runtime object" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-value-names.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

for program in generic_parameter_names nearest_value_wins constant_or_type; do
    for optimization in O0 O2; do
        built="$WORK/$program-$optimization"
        ELISA_STAGE1_BIN="$STAGE1" \
            bash "$ROOT/scripts/elisac_stage1.sh" "-$optimization" -emit obj -o "$built.o" "$SOURCES/$program.elisa" >/dev/null
        clang $ELISA_LD_ALLOW_UNDEFINED $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$built" "$built.o" "$RUNTIME"
        "$built" || { echo "value names smoke FAIL: $program at $optimization, check $?" >&2; exit 1; }
    done
done

# refused PROGRAM MESSAGE: the compiler refuses PROGRAM with MESSAGE.
refused() {
    if "$STAGE1" -emit check "$SOURCES/$1.neg.elisa" >"$WORK/refusal.txt" 2>&1; then
        echo "value names smoke FAIL: $1 was accepted" >&2
        exit 1
    fi
    grep -qF "$2" "$WORK/refusal.txt" || {
        echo "value names smoke FAIL: $1 was refused for another reason than expected:" >&2
        cat "$WORK/refusal.txt" >&2
        exit 1
    }
}
refused generic_range_length 'variable "made" expects usize[4], got darray[int]'
refused generic_match_arm '"Size" is a constant that a local or a parameter of the same name hides here'
refused private_constant_outside 'undefined identifier "Shape"'
refused variant_behind_constant 'has no field "Round"'

echo "value names smoke OK: generic parameters, qualified names, enclosing modules, imports, constants beside types"
