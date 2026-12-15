#!/usr/bin/env bash
# Compare a concrete receiver, a known pack, stable and alternating runtime
# choices with C method tables. The executable validates both choices first.
# Set ELISACORE_BIN and ELISA_STAGE1_BIN to the compiler products under test.
set -euo pipefail
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd -- "$here/../../.." && pwd)"
stage0="${ELISACORE_BIN:?set ELISACORE_BIN to the Stage0 executable}"
stage1="${ELISA_STAGE1_BIN:-$root/bin/elisac-stage1}"
bash "$root/scripts/assert_stage0_fresh.sh" "$stage0"
bash "$root/scripts/assert_stage1_fresh.sh" "$stage1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cc="${CC:-clang}"
"$cc" -std=c11 -O2 -Wall -Wextra -Werror -c "$here/measure.c" -o "$work/measure.o"
for compiler in "$stage0" "$stage1"; do
    printf '\n%s -O2\n' "$compiler"
    "$compiler" -O2 -emit llvm -o "$work/kernel.ll" "$here/kernel.elisa"
    if ! awk '
        /^define .*@known\(/ { known = 1; found = 1 }
        known && /call .*%[[:alnum:]_.]+\(/ { indirect = 1 }
        /^}/ { known = 0 }
        END { exit (!found || indirect) }
    ' "$work/kernel.ll"; then
        echo "$compiler did not eliminate indirect dispatch for the known receiver at O2" >&2
        exit 1
    fi
    "$compiler" -O2 -emit obj -o "$work/kernel.o" "$here/kernel.elisa"
    "$cc" "$work/measure.o" "$work/kernel.o" -o "$work/measure"
    "$work/measure"
done
