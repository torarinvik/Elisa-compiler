#!/usr/bin/env bash
# A generated header says above a prototype which argument must outlive what the function returns
# or changes, where the function's regions say that it is kept there, and nothing above the
# others.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
. "$ROOT/scripts/platform.sh"  # host flags and paths
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" || exit $?
FOLDER="$ROOT/test/repro/foreign_interfaces/exports_headers_and_linking"
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-header-kept.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "header kept arguments smoke FAIL: $1" >&2; exit 1; }

for mode in header:h obj:o; do
    bash "$ROOT/scripts/elisac_stage1.sh" -emit "${mode%:*}" -o "$WORK/header_kept_arguments.${mode#*:}" "$FOLDER/header_kept_arguments.elisa" >"$WORK/log" 2>&1 ||
        { cat "$WORK/log" >&2; fail "no ${mode%:*} was written"; }
done

grep -E '^//|arg[0-9]' "$WORK/header_kept_arguments.h" > "$WORK/functions" || true
diff - "$WORK/functions" <<'HEADER' || fail "the header says something else"
// What arg0 points to must outlive the result, which refers to it.
Bound bound_bind(const float *arg0, float arg1);
// What arg1 points to must outlive *arg0, which refers to it.
void bound_rebind(Bound *arg0, const float *arg1);
float bound_product(const Bound *arg0);
float weight_doubled(const float *arg0);
HEADER

"${ELISA_CLANG:-clang}" -std=c11 -Wall -Wextra -Werror -I "$WORK" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/caller" \
    "$FOLDER/header_kept_arguments.c" "$WORK/header_kept_arguments.o" "$RUNTIME" -lm || fail "the C caller does not compile"
status=0
"$WORK/caller" || status=$?
[[ "$status" == 0 ]] || fail "check $status of the C caller found a wrong value"
echo "header kept arguments smoke OK"
