#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
CLANG="${ELISA_CLANG:-$(command -v clang || true)}"
FIXTURE="$ROOT/test/parity/fixtures/string_views/darray_sview_empty_backing.elisa"

fail() { echo "darray sview backing smoke FAIL: $1" >&2; exit 1; }
[[ -x "$STAGE0" ]] || fail "missing Stage0 compiler: $STAGE0"
[[ -x "$STAGE1" ]] || fail "missing Stage1 compiler: $STAGE1"
[[ -x "$CLANG" ]] || fail "missing clang: $CLANG"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-sview-backing.XXXXXX")"
source "$ROOT/test/parity/shared/control_artifacts.sh"
elisa_control_artifacts "$WORK"
ulimit -c 0 || true

for stage in stage0 stage1; do
    compiler="$STAGE0"
    [[ "$stage" != stage1 ]] || compiler="$STAGE1"
    executable="$WORK/$stage"
    log="$WORK/$stage.log"
    if [[ "$stage" == stage0 ]]; then
        object="$WORK/$stage.o"
        "$compiler" -emit obj -O0 -o "$object" "$FIXTURE" >"$log" 2>&1 \
            || fail "$stage rejected borrowed or empty sview construction: $(tail -n 12 "$log")"
        "$CLANG" $ELISA_LINK_EXE_FLAGS -o "$executable" "$object" "${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}" >>"$log" 2>&1 \
            || fail "$stage object did not link: $(tail -n 12 "$log")"
    else
        "$compiler" -emit exe -O0 -o "$executable" "$FIXTURE" >"$log" 2>&1 \
            || fail "$stage rejected borrowed or empty sview construction: $(tail -n 12 "$log")"
    fi
    set +e
    "$executable"
    status=$?
    set -e
    [[ "$status" -eq 42 ]] \
        || fail "$stage returned $status; expected a readable NUL backing for an empty darray view"
    for target in 'mutable view[u8]' 'view[u16]'; do
        for source in text '"abc"' 'data.sview()'; do
            cat >"$WORK/invalid.elisa" <<EOF
def borrow(text: sview, data: view[u8]) -> $target:
    $source

def main() -> i32:
    0
EOF
            if "$compiler" -emit obj -O0 -o "$WORK/invalid.o" "$WORK/invalid.elisa" >"$log" 2>&1; then
                fail "$stage allowed a string to lend $target"
            fi
            grep -Fq 'return type expects' "$log" || fail "$stage missed the invalid return: $(tail -n 6 "$log")"
        done
    done
done

echo "darray sview backing smoke OK: borrowed receivers lower and empty views retain valid backing"
