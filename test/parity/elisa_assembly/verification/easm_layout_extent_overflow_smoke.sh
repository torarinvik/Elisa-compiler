#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
source "$ROOT/test/parity/shared/run_timeout.sh"
source "$ROOT/test/parity/shared/control_artifacts.sh"

[[ -x "$STAGE1" ]] || { echo "easm layout extent overflow smoke: missing stage1 compiler: $STAGE1" >&2; exit 2; }
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-easm-layout-extent.XXXXXX")"
elisa_control_artifacts "$WORK"

cat > "$WORK/malformed-required-size.easm" <<'EASM'
module malformed_required_size
target x86_64
layout Header size 16:
    0 value: u64 requires size >= 8junk
EASM
cat > "$WORK/overflow-required-size.easm" <<'EASM'
module overflow_required_size
target x86_64
layout Header size 16:
    0 value: u64 requires size >= 9223372036854775808
EASM
cat > "$WORK/overflow-field-extent.easm" <<'EASM'
module overflow_field_extent
target x86_64
layout Header size 16:
    9223372036854775804 value: u64
EASM

check_stdin_rejection() {
    local binary="$1" case_name="$2" source_file="$3" expected_code="$4"
    local output="$WORK/${case_name}.run.log"
    local status=0
    set +e
    elisa_run_timeout 20 "$binary" <"$source_file" >"$output" 2>&1
    status=$?
    set -e
    if [[ "$status" -ne 1 ]] || ! rg -Fq 'RESULT reject' "$output" || ! rg -Fq "CODE $expected_code" "$output"; then
        echo "easm layout extent overflow smoke: stdin driver did not reject $case_name with its parse diagnostic (status $status)" >&2
        cat "$output" >&2
        return 1
    fi
}

# The six compiles are independent and mostly front end, so they run ELISA_JOBS at a time
# before any program runs.
compile_program() {
    local source="$1" output="$2" optimization="$3"
    if ! elisa_run_timeout 300 "$STAGE1" -emit exe "-O${optimization}" -o "$output" "$source" >"$output.compile.log" 2>&1; then
        echo "easm layout extent overflow smoke: failed to compile $(basename "$source") at O$optimization" >&2
        cat "$output.compile.log" >&2
        return 1
    fi
}
source "$ROOT/test/parity/shared/host_jobs.sh"
compile_jobs="$(elisa_host_jobs)"
running=()
compile_failed=0
for optimization in 0 2; do
    for source in "$ROOT/test/breadth/easm/parsing/easm_layout_extent_overflow_smoke.elisa" \
                  "$ROOT/test/breadth/easm/parsing/easm_checked_decimal_parse_smoke.elisa" \
                  "$ROOT/test/breadth/easm_verify_stdin.elisa"; do
        compile_program "$source" "$WORK/$(basename "$source" .elisa)-O${optimization}" "$optimization" &
        running+=("$!")
        if (( ${#running[@]} >= compile_jobs )); then
            wait "${running[0]}" || compile_failed=1
            running=("${running[@]:1}")
        fi
    done
done
for pid in ${running[@]+"${running[@]}"}; do
    wait "$pid" || compile_failed=1
done
(( compile_failed == 0 )) || exit 1

for optimization in 0 2; do
    for source_name in easm_layout_extent_overflow_smoke easm_checked_decimal_parse_smoke; do
        fixture="$WORK/${source_name}-O${optimization}"
        if ! elisa_run_timeout 30 "$fixture" >"$WORK/${source_name}-O${optimization}.run.log" 2>&1; then
            echo "easm layout extent overflow smoke: $source_name failed at O$optimization" >&2
            cat "$WORK/${source_name}-O${optimization}.run.log" >&2
            exit 1
        fi
    done
    stdin_driver="$WORK/easm_verify_stdin-O${optimization}"
    check_stdin_rejection "$stdin_driver" "malformed-required-size-O${optimization}" "$WORK/malformed-required-size.easm" "invalid-layout-required-size"
    check_stdin_rejection "$stdin_driver" "overflow-required-size-O${optimization}" "$WORK/overflow-required-size.easm" "invalid-layout-required-size"
    check_stdin_rejection "$stdin_driver" "overflow-field-extent-O${optimization}" "$WORK/overflow-field-extent.easm" "layout-field-extent-overflow"
done

echo "easm layout extent overflow smoke OK: decimal and layout extents are checked through API and stdin at O0/O2"
