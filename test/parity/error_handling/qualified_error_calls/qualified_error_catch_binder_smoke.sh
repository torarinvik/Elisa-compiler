#!/usr/bin/env bash
# Two-compiler parity for the value `error fault:` binds when the callee names its error
# set through a module, as in `error[Wire::Fault]`.
#
# Such a callee reports its status in a row of its own, and stage1 gave the caught value
# that row's type instead of the set's. Converting it (`fault.i32()`) produced invalid LLVM
# IR, and passing it where the set is expected declined the function ("call expression").
# A callee that names the set bare was unaffected.
#
# The fixture checks every value itself and exits with the number of the first check that
# failed; stage0 and stage1 must both build it and both exit 0.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
WRAPPER="$ROOT/scripts/elisac_stage1.sh"
SOURCE="$ROOT/test/repro/error_handling/catch_qualified_families/catch_binder_of_qualified_family.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-qualified-catch-binder.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

"$STAGE0" -emit obj -O2 -o "$WORK/stage0.o" "$SOURCE" >/dev/null 2>&1
cc "$WORK/stage0.o" -o "$WORK/stage0"
"$WORK/stage0" || { echo "qualified error catch binder smoke FAILED: stage0 check $? did not hold" >&2; exit 1; }

for level in -O0 -O2; do
    bash "$WRAPPER" "$level" -emit exe -o "$WORK/stage1" "$SOURCE" >"$WORK/build.log" 2>&1 || {
        echo "qualified error catch binder smoke FAILED: stage1 $level cannot build the fixture: $(grep -v 'warning:' "$WORK/build.log" | head -5)" >&2
        exit 1
    }
    "$WORK/stage1" || { echo "qualified error catch binder smoke FAILED at $level: stage1 check $? did not hold" >&2; exit 1; }
done
echo "qualified error catch binder parity OK: stage0 and stage1 exit 0"
