#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
source "$ROOT/test/parity/shared/run_timeout.sh"

[[ -x "$STAGE1" ]] || { echo "runtime string allocation smoke: missing stage1 compiler: $STAGE1" >&2; exit 2; }
[[ -x "$STAGE0" ]] || { echo "runtime string allocation smoke: missing stage0 compiler: $STAGE0" >&2; exit 2; }
command -v clang >/dev/null 2>&1 || { echo "runtime string allocation smoke: clang is required to link the stage0 runtime" >&2; exit 2; }
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-runtime-string-size.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
source "$ROOT/test/parity/shared/stage0_programs.sh"
source "$ROOT/test/parity/shared/native_optional_hook_objects.sh"
elisa_native_optional_hook_objects "$WORK" "$ROOT"
ulimit -c 0 || true

compile_case() {
    local compiler="$1" stage="$2" case_name="$3" optimization="$4"
    local source_file="$ROOT/test/parity/fixtures/runtime_safety/runtime_string_allocation_${case_name}.elisa"
    local stem="$WORK/${stage}-${case_name}-O${optimization}"
    local log="$stem.compile.log"
    if [[ "$stage" == stage1 ]]; then
        if ! "$compiler" -emit exe "-O${optimization}" -o "$stem" "$source_file" >"$log" 2>&1; then
            echo "runtime string allocation smoke: stage1 failed to compile $case_name at O$optimization" >&2
            cat "$log" >&2
            exit 1
        fi
    else
        local archive="$stem.a"
        if ! "$compiler" -emit c-archive "-O${optimization}" -o "$archive" "$source_file" >"$log" 2>&1; then
            echo "runtime string allocation smoke: stage0 failed to compile $case_name at O$optimization" >&2
            cat "$log" >&2
            exit 1
        fi
        if ! clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS $ELISA_STAGE0_ARCHIVE_FLAGS -o "$stem" "$archive" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}" >"$log" 2>&1; then
            echo "runtime string allocation smoke: failed to link stage0 $case_name at O$optimization" >&2
            cat "$log" >&2
            exit 1
        fi
    fi
}

for optimization in 0 2; do
    for case_name in valid add_overflow narrow_overflow append_overflow; do
        compile_case "$STAGE1" stage1 "$case_name" "$optimization"
        compile_case "$STAGE0" stage0 "$case_name" "$optimization"
    done
done

for optimization in 0 2; do
    for stage in stage1 stage0; do
        valid="$WORK/${stage}-valid-O${optimization}"
        valid_log="$valid.run.log"
        set +e
        elisa_run_timeout 10 "$valid" >"$valid_log" 2>&1
        valid_status=$?
        set -e
        [[ "$valid_status" -eq 0 ]] || { echo "runtime string allocation smoke: valid string operations failed on $stage O$optimization (status $valid_status)" >&2; cat "$valid_log" >&2; exit 1; }

        for case_name in add_overflow narrow_overflow append_overflow; do
            executable="$WORK/${stage}-${case_name}-O${optimization}"
            log="$executable.run.log"
            set +e
            run_program_of "$stage" 10 "$executable" >"$log" 2>&1
            run_status=$?
            set -e
            [[ "$run_status" -ne 0 ]] || { echo "runtime string allocation smoke: $case_name returned normally on $stage O$optimization" >&2; exit 1; }
            expected="runtime size arithmetic overflow"
            if [[ "$case_name" == narrow_overflow ]]; then
                expected="runtime allocation size exceeds allocator API range"
            elif [[ "$case_name" == append_overflow ]]; then
                expected="f-string append exceeds allocation"
            fi
            rg -Fq "$expected" "$log" || { echo "runtime string allocation smoke: $case_name failed without expected panic on $stage O$optimization" >&2; cat "$log" >&2; exit 1; }
        done
    done
done

echo "runtime string allocation smoke OK: checked growth, narrowing, f-string extent, and ordinary string operations on stage0/stage1 at O0/O2"
