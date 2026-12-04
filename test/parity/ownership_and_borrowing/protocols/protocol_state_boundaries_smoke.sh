#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# A protocol family's state is part of a value's type. Every fixture under
# fixtures/protocol_states/accepted must build with both compilers and return 0
# at O0 and O2. Every fixture under fixtures/protocol_states/rejected, grouped
# in one folder per rule, must be refused by both, with the message its header
# names:
#   `# rejects: TEXT`         both compilers report TEXT at the same line and column;
#   `# stage0 rejects: TEXT`  Stage0 reports TEXT;
#   `# stage1 rejects: TEXT`  Stage1 reports TEXT.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
FIXTURES="$ROOT/test/parity/fixtures/protocol_states"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
RUNTIME="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
source "$ROOT/test/parity/shared/run_timeout.sh"

[[ -x "$STAGE0" ]] || { echo "protocol state smoke FAIL: no stage0" >&2; exit 1; }
[[ -x "$STAGE1" ]] || { echo "protocol state smoke FAIL: no stage1" >&2; exit 1; }
[[ -f "$RUNTIME" ]] || { echo "protocol state smoke FAIL: no runtime object" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-protocol-states.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failures=0

fail() {
    echo "protocol state smoke FAIL: $*" >&2
    failures=$((failures + 1))
}

# The text after `# <marker>: ` in the fixture's header, or nothing.
header_text() {
    sed -n "s/^# $2: //p" "$1" | head -n 1
}

for fixture in "$FIXTURES"/accepted/*.elisa; do
    name="$(basename "$fixture" .elisa)"
    for optimization in O0 O2; do
        stage=0
        for compiler in "$STAGE0" "$STAGE1"; do
            output="$WORK/$name-$optimization-$stage"
            if ! elisa_run_timeout 120 "$compiler" -emit obj "-$optimization" -o "$output.o" "$fixture" >"$output.log" 2>&1; then
                fail "$name ($optimization): stage$stage refused it"
                cat "$output.log" >&2
            else
                clang $ELISA_LD_ALLOW_UNDEFINED $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$output" "$output.o" "$RUNTIME"
                set +e
                elisa_run_timeout 10 "$output"
                status=$?
                set -e
                [[ "$status" -eq 0 ]] || fail "$name ($optimization): stage$stage program returned $status"
            fi
            stage=$((stage + 1))
        done
    done
done

for fixture in "$FIXTURES"/rejected/*/*.elisa; do
    name="$(basename "$(dirname "$fixture")")-$(basename "$fixture" .elisa)"
    shared="$(header_text "$fixture" rejects)"
    stage=0
    for compiler in "$STAGE0" "$STAGE1"; do
        log="$WORK/$name-$stage.log"
        set +e
        elisa_run_timeout 120 "$compiler" -emit obj -o "$WORK/$name-$stage.o" "$fixture" >"$log" 2>&1
        status=$?
        set -e
        expected="$(header_text "$fixture" "stage$stage rejects")"
        expected="${expected:-$shared}"
        if [[ -z "$expected" ]]; then
            fail "$name: no expected message for stage$stage in its header"
        elif [[ "$status" -ne 1 ]]; then
            fail "$name: stage$stage returned $status, expected a rejection"
            cat "$log" >&2
        elif ! grep -qF -- "$expected" "$log"; then
            fail "$name: stage$stage did not report: $expected"
            cat "$log" >&2
        fi
        stage=$((stage + 1))
    done
    if [[ -n "$shared" ]]; then
        # The file, line and column before the message; a compiler may say more after it.
        stage0_line="$(grep -F -m 1 -- "$shared" "$WORK/$name-0.log" || true)"
        stage1_line="$(grep -F -m 1 -- "$shared" "$WORK/$name-1.log" || true)"
        stage0_place="${stage0_line%%"$shared"*}"
        stage1_place="${stage1_line%%"$shared"*}"
        [[ -z "$stage0_line" || -z "$stage1_line" || "$stage0_place" == "$stage1_place" ]] || fail "$name: the compilers report it at different places: '$stage0_place' and '$stage1_place'"
    fi
done

[[ "$failures" -eq 0 ]] || { echo "protocol state smoke FAILED: $failures failures" >&2; exit 1; }
echo "protocol state smoke OK: accepted programs agree at O0/O2, and both compilers refuse each wrong state with its message"
