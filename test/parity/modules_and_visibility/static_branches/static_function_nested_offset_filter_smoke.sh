#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/test/parity/shared/resolve_elisac.sh"
S0="${ELISA_STAGE0_BIN:-$ELISACORE_BIN}"
S1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/static-function-offset-filter.XXXXXX")"
trap 'rc=$?; if [[ "$rc" -eq 0 ]]; then rm -rf "$WORK"; else echo "static-function offset-filter artifacts retained at $WORK" >&2; fi; exit "$rc"' EXIT

fail() { echo "static-function offset-filter smoke FAIL: $*" >&2; exit 1; }
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$S0"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$S1"

for row in "stage0:$S0" "stage1:$S1"; do
    stage="${row%%:*}"
    compiler="${row#*:}"
    if ! "$compiler" -emit llvm -o "$WORK/$stage.ll" "$ROOT/test/repro/modules_and_visibility/static_scopes/static_function_nested_offset_filter.elisa" >"$WORK/$stage.out" 2>"$WORK/$stage.err"; then
        fail "$stage rejected nested/module static functions: $(cat "$WORK/$stage.err")"
    fi
    helper_defs="$(grep -Ec '^[[:space:]]*define .*helper' "$WORK/$stage.ll" || true)"
    [[ "$helper_defs" -eq 1 ]] || fail "$stage should emit only the same-line runtime helper, found $helper_defs definitions"
done

# An impl takes only `def`, `type` and `override def` members, so both compilers refuse
# a `static def` there with Stage0's sentence.
printf 'struct Value:\n    amount: i64\n\nimpl Value:\n    static def compile_only_impl() -> i64:\n        return 5\n\ndef main() -> i64:\n    return 0\n' > "$WORK/static_impl_member.elisa"
for row in "stage0:$S0" "stage1:$S1"; do
    stage="${row%%:*}"
    compiler="${row#*:}"
    if "$compiler" -emit llvm -o "$WORK/$stage-impl.ll" "$WORK/static_impl_member.elisa" >"$WORK/$stage-impl.out" 2>"$WORK/$stage-impl.err"; then
        fail "$stage accepted a static def inside an impl"
    fi
    grep -Fq ':5:5-11: expected impl member declaration, got static' "$WORK/$stage-impl.err" || fail "$stage refused a static impl member without Stage0's sentence: $(cat "$WORK/$stage-impl.err")"
done

echo 'nested static functions are filtered by exact source identity in modules; impls refuse static members'
