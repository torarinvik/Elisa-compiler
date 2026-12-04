# shellcheck shell=bash
# Backend smoke — the CASE POOL: runs the smoke's ~600 independent cases several at a time.
#
# Sourced by backend_native_smoke.sh before the case files. Each case helper (run_case,
# diff_case, ...) is split in two: `<helper>_now` does the work exactly as before, and
# `<helper>` hands it to `backend_case_spawn`, which runs it in a background subshell.
#
# What stays exactly as in a one-at-a-time run:
#   * the counters. A case subshell starts from pass=0 total=0 and records what it added;
#     `backend_cases_drain` adds those records to the parent's pass and total, in case order.
#   * the log. Each case's stdout and stderr are kept in its own files and replayed in case
#     order, so the log reads the same whatever finished first.
#   * the files. Two cases with the same name write the same $BUILD paths; a case whose
#     name is still running drains the pool first, so they never overlap.
#   * a lost case. A case whose subshell died without recording counts as one failed check.
#
# Code between cases that READS a file an earlier case wrote must call
# `backend_cases_drain` first, so the earlier case has finished.
#
# Width: ELISA_JOBS (run_all exports each check's share), else the host's core count.
source "$ROOT/test/parity/shared/host_jobs.sh"
BACKEND_CASE_JOBS="$(elisa_host_jobs)"
BACKEND_CASE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/backend-smoke-cases.XXXXXX")"
backend_case_spawned=0
backend_case_drained=0
backend_case_names_running=" "

# A token semaphore: the fifo holds one byte per free slot. Taking a byte starts a case;
# the case's subshell gives it back when it exits, however it exits.
mkfifo "$BACKEND_CASE_DIR/slots"
exec 9<>"$BACKEND_CASE_DIR/slots"
for ((slot = 0; slot < BACKEND_CASE_JOBS; slot++)); do printf x >&9; done

backend_case_cleanup() {
    local running
    running="$(jobs -p)"
    [ -z "$running" ] || kill $running 2>/dev/null
    wait 2>/dev/null
    rm -rf "$BACKEND_CASE_DIR"
}
trap backend_case_cleanup EXIT

# backend_case_spawn <body-function> <case-name> <arguments...>
backend_case_spawn() {
    local body="$1" name="$2" record token
    case "$backend_case_names_running" in
        *" $name "*) backend_cases_drain ;;
    esac
    backend_case_names_running="$backend_case_names_running$name "
    backend_case_spawned=$((backend_case_spawned + 1))
    record="$BACKEND_CASE_DIR/$(printf '%06d' "$backend_case_spawned")"
    printf '%s\n' "$name" >"$record.name"
    read -r -n 1 -u 9 token
    (
        trap 'printf x >&9' EXIT
        pass=0
        total=0
        helper_missing=0
        shift
        "$body" "$@" >"$record.out" 2>"$record.err" </dev/null
        printf '%s %s %s\n' "$pass" "$total" "$helper_missing" >"$record.counts"
    ) &
}

# Wait for every running case, then add their counts and replay their output in case order.
backend_cases_drain() {
    local record case_pass case_total case_missing
    wait
    while [ "$backend_case_drained" -lt "$backend_case_spawned" ]; do
        backend_case_drained=$((backend_case_drained + 1))
        record="$BACKEND_CASE_DIR/$(printf '%06d' "$backend_case_drained")"
        [ -f "$record.out" ] && cat "$record.out"
        [ -f "$record.err" ] && cat "$record.err" >&2
        if read -r case_pass case_total case_missing 2>/dev/null <"$record.counts"; then
            pass=$((pass + case_pass))
            total=$((total + case_total))
            [ "$case_missing" -eq 0 ] || helper_missing=1
        else
            total=$((total + 1))
            echo "  FAIL $(cat "$record.name"): its case ended without recording a result"
        fi
        rm -f "$record.name" "$record.out" "$record.err" "$record.counts"
    done
    backend_case_names_running=" "
}
