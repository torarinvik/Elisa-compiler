#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A field-function alias is lexical metadata. A shadowing block must remove its alias without
# removing an outer alias, and a stale inner alias must never make an otherwise invalid labelled
# call compile against the wrong function signature.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
VALID="$ROOT/test/fixtures/ownership/fn_field_alias_scope_preserve.elisa"
REJECT="$ROOT/test/fixtures/ownership/fn_field_alias_scope_leak.elisa"

[[ -x "$STAGE1" ]] || { echo "fn-field alias scope smoke FAIL: no stage1 at $STAGE1" >&2; exit 1; }

compile_and_run() {
    local compiler="$1" tag="$2" source="$3" expected="$4"
    local object="$WORK/$tag.o" binary="$WORK/$tag"
    "$compiler" -emit obj -O0 -o "$object" "$source" >"$WORK/$tag.log" 2>&1
    clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$binary" "$object" "${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
    set +e
    "$binary"
    local actual=$?
    set -e
    [[ "$actual" -eq "$expected" ]] || {
        echo "fn-field alias scope smoke FAIL: $tag returned $actual, expected $expected" >&2
        exit 1
    }
}

compile_and_run "$STAGE1" stage1-valid "$VALID" 23
if [[ -x "$STAGE0" ]]; then
    compile_and_run "$STAGE0" stage0-valid "$VALID" 23
fi

for compiler_tag in stage1 stage0; do
    compiler="$STAGE1"
    [[ "$compiler_tag" == stage0 && -x "$STAGE0" ]] && compiler="$STAGE0"
    [[ "$compiler_tag" == stage0 && ! -x "$STAGE0" ]] && continue
    if "$compiler" -emit obj -O0 -o "$WORK/$compiler_tag-reject.o" "$REJECT" >"$WORK/$compiler_tag-reject.log" 2>&1; then
        echo "fn-field alias scope smoke FAIL: $compiler_tag accepted stale alias" >&2
        exit 1
    fi
done

echo "fn-field alias scope smoke OK: lexical aliases are restored and preserved correctly"
