#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/process_rss.sh"  # resident memory of a running program
# The behavioural differential: compile a corpus of real programs with both compilers, run
# both, and require the same exit code. The other parity checks ask whether Stage1 accepts
# what Stage0 accepts; this one asks whether its programs compute the same answer.
#
#   differential_corpus.sh [--verbose]   the check
#   differential_corpus.sh --audit       ask Stage0 again about every recorded answer
#   differential_corpus.sh --record      write the recorded answers again from Stage0
#
# Outcomes per program:
#   MATCH     both compiled, linked and ran, with the same exit code
#   MISMATCH  both ran, with different exit codes: a silent miscompile
#   DECLINED  Stage0 built it and Stage1 could not compile or link it
#   SKIP      Stage0 could not build it, so there is no answer to compare with
# A mismatch or a decline fails the check. So does a skip: a program that stops building is
# a test that stopped testing, and it is either repaired or recorded as refused.
#
# RECORDED ANSWERS (test/fixtures/differential_corpus.oracle.tsv, `PROGRAM<TAB>ANSWER`):
#   refused   Stage0 does not build the program. The check leaves it out.
#   0..255    The exit code of the program Stage0 builds. Only for a program that includes the
#             compiler's own sources: Stage0 analyses those sources again for every such
#             program, which takes longer than the rest of the corpus together. The check
#             builds the program with Stage1 alone and holds it to this answer.
# --audit runs Stage0 on every program and fails when a recorded answer no longer holds;
# --record writes the table from what Stage0 answers. Neither runs in the gate. Run --audit
# after a change to Stage0 or to the programs, and --record to accept what it reports.
#
# --verbose also lists the slowest compiles, by wall seconds, with the compiler that ran them.
#
# Every program is independent, so the programs run under `xargs -P` (ELISA_CORPUS_JOBS, else
# the gate's share ELISA_JOBS, else the core count); the script re-enters itself as
# `--batch WORK SOURCE...`. Each worker writes one result file per program under WORK/res.
#
# gate-shards: 8 — the gate runs this corpus as 8 checks (more on a wide pool), each over its
# share of the programs (test/parity/shared/gate_runner/gate_shard.sh).
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
# Stage0 compiles go through tools/s0cache (run_all.sh already routes them there). It caches
# objects only for an explicit worker count, so pass Stage0's own default, the host's CPUs.
if [[ "${ELISA_S0_CACHE:-1}" != 0 && -z "${ELISA_S0_REAL:-}" ]]; then
    export ELISA_S0_REAL="$ELISACORE_BIN"
    ELISACORE_BIN="$ROOT/tools/s0cache"
fi
STAGE0_CODEGEN_JOBS="${ELISACORE_CODEGEN_JOBS:-$(getconf _NPROCESSORS_ONLN)}"
# Both compilers are checked fresh once before the first compile and once after the last
# (test/parity/shared/compiler_freshness_bracket.sh), and the workers and every wrapper
# compile inside skip their own check. A worker started by hand still checks for itself.
if [[ "${1:-}" == "--batch" || "${1:-}" == "--one" ]]; then
    bash "$ROOT/scripts/assert_stage0_fresh.sh" "$ELISACORE_BIN" || exit $?
    bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
else
    source "$ROOT/test/parity/shared/compiler_freshness_bracket.sh"
    compiler_freshness_bracket_open "$STAGE1" "$ELISACORE_BIN" || exit $?
fi
RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
ORACLE_TABLE="${ELISA_CORPUS_ORACLE_TABLE:-$ROOT/test/fixtures/differential_corpus.oracle.tsv}"
VERBOSE=0
[[ "${1:-}" == "--verbose" ]] && VERBOSE=1
# CORPUS_MODE: `check`, or `audit` and `record`, which ask Stage0 about every program and run
# no Stage1 compile. Workers inherit it.
if [[ "${1:-}" == "--audit" || "${1:-}" == "--record" ]]; then
    export CORPUS_MODE="${1#--}"
fi
CORPUS_MODE="${CORPUS_MODE:-check}"

[ -x "$ELISACORE_BIN" ] || { echo "differential_corpus FAIL: no stage0 at $ELISACORE_BIN" >&2; exit 1; }
[ -x "$STAGE1" ] || { echo "differential_corpus FAIL: no stage1 seed at $STAGE1" >&2; exit 1; }
[ -f "$RUNTIME_OBJ" ] || { echo "differential_corpus FAIL: no runtime object" >&2; exit 1; }

# Worker mode (`--batch <work> <src>...`) receives the parent's work dir and must not create or
# clean one. (`set -u` above: an unset WORK in a worker used to kill it silently.)
if [[ "${1:-}" == "--batch" || "${1:-}" == "--one" ]]; then
    WORK="$2"
else
    WORK="$(mktemp -d)"
    cleanup_corpus() {
        local status=$?
        if [[ "$status" -eq 0 ]]; then
            rm -rf "$WORK"
        else
            echo "differential corpus: failure evidence retained at $WORK" >&2
        fi
    }
    trap cleanup_corpus EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
fi

# Objects that include the Elisa runtime may call the optional profiler hooks even when
# profiling is disabled.  On Darwin an omitted hook is a null dynamic-lookup target, and a
# corpus oracle then either fails to link or crashes before it can arbitrate stage1.  Build
# the same weak hook shim used by the backend smoke tests once in the parent work directory;
# workers only read this immutable object.
PROFILE_HOOK_OBJ="$WORK/profile_hooks.o"
if [[ ! -f "$PROFILE_HOOK_OBJ" ]]; then
    clang -c -O2 -o "$PROFILE_HOOK_OBJ" "$ROOT/test/parity/profile_hooks.c" || {
        echo "differential_corpus FAILED: could not compile profiler hooks" >&2
        exit 2
    }
fi
source "$ROOT/test/parity/shared/stage0_run_cache.sh"
if [[ "${1:-}" != "--batch" && "${1:-}" != "--one" ]]; then
    stage0_run_cache_open
fi

# Every compile and every run is bounded: a program that loops forever is a failure, not a
# hang. An expiry is retried once with a wider budget before it is believed, because on a
# loaded host a slow start on one side of the comparison would otherwise read as a mismatch.
# ELISA_CORPUS_TIMEOUT_SCALE multiplies every budget below (integer, default 1) for a slow
# host; scale the budgets, never loosen one program's.
CORPUS_TIMEOUT_SCALE="${ELISA_CORPUS_TIMEOUT_SCALE:-1}"
[[ "$CORPUS_TIMEOUT_SCALE" =~ ^[1-9][0-9]*$ ]] || { echo "ELISA_CORPUS_TIMEOUT_SCALE must be a positive integer" >&2; exit 2; }
RUN_TIMEOUT=$((10 * CORPUS_TIMEOUT_SCALE))
RUN_RETRY_TIMEOUT=$((30 * CORPUS_TIMEOUT_SCALE))
LONG_TIMEOUT="${ELISA_CORPUS_LONG_TIMEOUT:-$((180 * CORPUS_TIMEOUT_SCALE))}"
# `timeout` reports an expiry as exit 124, and a program may return 124 itself (two corpus
# programs do). The two are told apart by elapsed time: only a 124 that took the whole budget
# is an expiry. Each helper leaves the outcome in BOUNDED_STATUS: the program's own exit code,
# or EXPIRED, which no exit code can equal.
EXPIRED=1000
# A program a compiler got wrong can allocate in a loop and take the host's memory within
# seconds, so every corpus program runs within ELISA_CORPUS_RUN_MAX_RSS_KB of resident memory
# (default 4 GB). A run stopped there ends as OVER_MEMORY, which no exit code can equal either.
OVER_MEMORY=1001
RUN_MAX_RSS_KB="${ELISA_CORPUS_RUN_MAX_RSS_KB:-4194304}"
BOUNDED_STATUS=0
bounded() {
    local budget="$1" started=$SECONDS status
    shift
    timeout "$budget" "$@"
    status=$?
    if [ "$status" -eq 124 ] && [ $((SECONDS - started)) -ge "$budget" ]; then status=$EXPIRED; fi
    BOUNDED_STATUS=$status
}
# Runs a compiled program for at most $1 seconds and RUN_MAX_RSS_KB of resident memory, and
# leaves its exit code, EXPIRED or OVER_MEMORY in BOUNDED_STATUS. The program is watched the
# way the Stage1 driver's memory guard watches a compile: polls that back off from 2 ms to
# 50 ms, without forking on Linux (scripts/process_rss.sh).
bounded_program() {
    local budget="$1" started=$SECONDS pid poll_us=2000 verdict=""
    shift
    "$@" &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        process_observe "$pid"
        [[ "$PROCESS_STATE" == Z ]] && break
        if [[ -n "$PROCESS_RSS_KB" && "$PROCESS_RSS_KB" -gt "$RUN_MAX_RSS_KB" ]]; then
            verdict=$OVER_MEMORY
        elif (( SECONDS - started >= budget )); then
            verdict=$EXPIRED
        fi
        if [[ -n "$verdict" ]]; then
            kill -KILL "$pid" 2>/dev/null
            wait "$pid" 2>/dev/null
            BOUNDED_STATUS=$verdict
            return
        fi
        process_us_to_seconds "$poll_us"
        process_sleep "$PROCESS_SECONDS"
        poll_us=$(( poll_us * 2 ))
        (( poll_us > 50000 )) && poll_us=50000
    done
    wait "$pid"
    BOUNDED_STATUS=$?
}
# A run's outcome as a report shows it.
outcome_label() {
    case "$1" in
        "$EXPIRED") echo timeout ;;
        "$OVER_MEMORY") echo over-memory ;;
        *) echo "$1" ;;
    esac
}
RUN() {
    bounded_program "$RUN_TIMEOUT" "$@" >/dev/null 2>&1 </dev/null
    if [ "$BOUNDED_STATUS" -eq "$EXPIRED" ]; then bounded_program "$RUN_RETRY_TIMEOUT" "$@" >/dev/null 2>&1 </dev/null; fi
}
# The last budget, for a program that expired both others while the other compiler answered:
# a loaded host can stretch a thread or pool fixture that far. A real runaway expires this
# one too and is still reported.
RUN_LONG() {
    bounded_program "$LONG_TIMEOUT" "$@" >/dev/null 2>&1 </dev/null
}
COMPILE_TIMEOUT=$((60 * CORPUS_TIMEOUT_SCALE))
# Compiles follow the same rule: an expired compile is a TIMEOUT, never a decline. Every
# labelled compile appends its wall seconds to $WORK/compile_times for --verbose.
COMPILE() {
    local compile_started=$SECONDS
    bounded "$COMPILE_TIMEOUT" "$@" >"${COMPILE_LOG:-/dev/null}" 2>&1 </dev/null
    if [ "$BOUNDED_STATUS" -eq "$EXPIRED" ]; then
        bounded "$LONG_TIMEOUT" "$@" >>"${COMPILE_LOG:-/dev/null}" 2>&1 </dev/null
    fi
    if [ -n "${COMPILE_LABEL:-}" ]; then
        printf '%s\t%s\n' "$((SECONDS - compile_started))" "$COMPILE_LABEL" >> "$WORK/compile_times"
    fi
    [ "$BOUNDED_STATUS" -eq 0 ]
}

# Links an object into a runnable program. Three recipes, tried in order:
#   1. object + runtime: the ordinary program.
#   2. object alone: a program that includes the standard library defines the runtime itself,
#      so adding the runtime object would duplicate every symbol.
#   3. object + runtime + libLLVM: a program that drives the backend calls LLVM-C directly.
# Both compilers' objects go through this function, so the comparison stays fair.
LLVM_CONFIG="${LLVM_CONFIG:-$ELISA_LLVM_BIN_DIR/llvm-config}"
LLVM_LIBDIR="$("$LLVM_CONFIG" --libdir 2>/dev/null || true)"
#
# GNU ld is asked to ignore unresolved symbols (tools/linux_shim/clang), so on Linux recipe 2
# would also link a program that needs the runtime and lacks it, and the program would then
# crash at its first runtime call. A Linux link is therefore refused when the executable
# leaves unresolved a symbol the runtime defines. Other unresolved names stay accepted, as
# Apple ld accepts them after dead stripping: an extern referenced only from dead code.
RUNTIME_DEFINED="$WORK/runtime_defined.txt"
if [[ "$(uname -s)" == Linux && ! -f "$RUNTIME_DEFINED" ]]; then
    nm --defined-only "$RUNTIME_OBJ" 2>/dev/null | awk 'NF==3 {print $3}' | sort -u > "$RUNTIME_DEFINED.$$"
    mv -f "$RUNTIME_DEFINED.$$" "$RUNTIME_DEFINED"
fi
link_resolved() {
    [ "$(uname -s)" = Linux ] || return 0
    ! nm -u "$1" 2>/dev/null | awk '$1=="U" && $2 !~ /@/ {print $2}' | sort -u \
        | comm -12 - "$RUNTIME_DEFINED" | grep -q .
}
link_program() {
    local out="$1" obj="$2"
    clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$out" "$obj" "$RUNTIME_OBJ" "$PROFILE_HOOK_OBJ" >/dev/null 2>&1 && link_resolved "$out" && return 0
    clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$out" "$obj" "$PROFILE_HOOK_OBJ" >/dev/null 2>&1 && link_resolved "$out" && return 0
    [ -n "$LLVM_LIBDIR" ] || return 1
    clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$out" "$obj" "$RUNTIME_OBJ" "$PROFILE_HOOK_OBJ" \
        -L"$LLVM_LIBDIR" $ELISA_LLVM_LIBS $ELISA_LINK_EXE_FLAGS -Wl,-rpath,"$LLVM_LIBDIR" >/dev/null 2>&1 && link_resolved "$out" && return 0
    return 1
}

# Programs with a triaged intermittent Stage1 failure, by name. Add one only with a recorded
# reproducer; empty is the goal.
KNOWN_INTERMITTENT=()


# The corpus: every .elisa file with a top-level `main` under test/ and, when present, in the
# Stage0 tree, whose programs use constructs the compiler's own sources never do. Left out:
#   repro/ folders   minimal demonstrations of filed bugs, kept because the compilers disagree
#   *.xfail.elisa    documented divergences that test/differential/run_differential.sh tracks
#   *.neg.elisa      programs Stage1 rejects on purpose; a smoke of their own asserts each
#   a file with the line `# corpus: deliberate-decline`, for the same reason
#   build output, which may hold whole stale copies of the compiler
# The paths contain spaces, so the folders are an array and every pipe is NUL-separated.
CORPUS_DIRS=("$ROOT/test")
[ -d "$ELISA_CORE" ] && CORPUS_DIRS+=("$ELISA_CORE")

if [[ "${1:-}" != "--batch" && "${1:-}" != "--one" ]]; then
    find "${CORPUS_DIRS[@]}" \( -path "$ELISA_CORE/build" -o -path "$ELISA_CORE/compiler/build" -o -path "$ROOT/test/_probe" \) -prune -o -name '*.elisa' -print0 2>/dev/null \
      | xargs -0 grep -l '^def main' 2>/dev/null \
      | grep -v '/repro/' \
      | grep -v '\.xfail\.elisa$' \
      | grep -v '\.neg\.elisa$' \
      | tr '\n' '\0' | xargs -0 grep -L 'corpus: deliberate-decline' 2>/dev/null \
      | sort > "$WORK/all_programs.txt"
    # This run's shard of the corpus: all of it unless the gate split the check.
    source "$ROOT/test/parity/shared/gate_runner/gate_shard.sh"
    corpus_size="$(wc -l < "$WORK/all_programs.txt" | tr -d '[:space:]')"
    # The recorded answers decide what runs: see corpus_oracle.py.
    python3 "$ROOT/test/parity/driver_and_tooling/whole_program_oracles/corpus_oracle.py" \
        plan "$ROOT" "$ELISA_CORE" "$ORACLE_TABLE" "$CORPUS_MODE" "$WORK" || exit 1
    left_out=$(( corpus_size - $(wc -l < "$WORK/selected.txt") ))
    gate_shard_lines < "$WORK/selected.txt" > "$WORK/programs.txt"
    if [[ "$corpus_size" -gt 0 && ! -s "$WORK/programs.txt" ]]; then
        gate_shard_nothing_to_do "differential corpus" "$corpus_size"
    fi
fi

# Stage0 gives no program to compare with. The check reports that as a SKIP; --audit and
# --record take it as the program's answer.
oracle_refuses() {
    local name="$1" src="$2" detail="$3"
    if [[ "$CORPUS_MODE" == check ]]; then
        printf 'SKIP\t%s\t%s\n' "$name" "$detail"
    else
        printf 'ANSWER\t%s\trefused\t%s\n' "$name" "$src"
    fi
}

# Builds SRC with Stage1 into WORK_DIR/s1 and prints the result line when it cannot.
build_with_stage1() {
    local name="$1" src="$2" work="$3"
    local COMPILE_LOG="$work/stage1.compile.log" COMPILE_LABEL="stage1 $src"
    if ! COMPILE env ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" -o "$work/s1.o" "$src"; then
        if [[ "$BOUNDED_STATUS" -eq "$EXPIRED" ]]; then
            printf 'TIMEOUT\t%s\tstage1 compile; log=%s\n' "$name" "$COMPILE_LOG"
        else
            printf 'DECLINED\t%s\t(compile exit=%s; log=%s)\n' "$name" "$BOUNDED_STATUS" "$COMPILE_LOG"
        fi
        return 1
    fi
    if ! link_program "$work/s1" "$work/s1.o"; then
        printf 'DECLINED\t%s\t(link: a declined function was dropped)\n' "$name"
        return 1
    fi
}

# A program with a recorded exit code: Stage1 alone builds it and is held to that answer.
# A different answer must repeat before it counts, with the long budget if the run expired.
one_recorded_program() {
    local name="$1" src="$2" work="$3" recorded="$4" s1_rc
    build_with_stage1 "$name" "$src" "$work" || return 0
    RUN "$work/s1"; s1_rc=$BOUNDED_STATUS
    if [[ "$s1_rc" -ne "$recorded" ]]; then
        RUN_LONG "$work/s1"; s1_rc=$BOUNDED_STATUS
    fi
    if [[ "$s1_rc" -eq "$EXPIRED" ]]; then
        printf 'TIMEOUT\t%s\tstage1 run; executable=%s\n' "$name" "$work/s1"
    elif [[ "$s1_rc" -eq "$recorded" ]]; then
        printf 'MATCH\t%s\t\n' "$name"
    else
        printf 'MISMATCH\t%s\t%s\n' "$name" "$(printf '%-44s recorded=%-4s stage1=%-4s  %s' "$name" "$recorded" "$(outcome_label "$s1_rc")" "$src")"
    fi
}

# ---- one program (worker mode). Prints exactly one line: KIND<TAB>name<TAB>detail
one_program() {
    local src="$1" name work recorded=""
    name="$(basename "$src" .elisa)"
    # A private work dir per program: two corpus files may share a basename.
    work="$(mktemp -d "$WORK/p.XXXXXX")"
    recorded="$(awk -F'\t' -v program="$src" '$1 == program {print $2}' "$WORK/recorded.tsv")"
    if [[ -n "$recorded" ]]; then
        one_recorded_program "$name" "$src" "$work" "$recorded"
        return 0
    fi
    # ---- stage0 is the ORACLE. If IT cannot produce a running program, this file is not
    # a parity signal (a fixture meant to fail to compile, a driver needing stdin, ...).
    local COMPILE_LOG="$work/stage0.compile.log" COMPILE_LABEL="stage0 $src" compile_status
    # Each fixture gets a single oracle invocation. Finish its analysis within
    # the existing compile deadline instead of returning a resumable checkpoint.
    if COMPILE env ELISACORE_ANALYSIS_BOOTSTRAP=0 ELISACORE_CODEGEN_JOBS="$STAGE0_CODEGEN_JOBS" \
            "$ELISACORE_BIN" -emit obj -o "$work/s0.o" "$src"; then
        :
    else
        compile_status=$BOUNDED_STATUS
        if [[ "$compile_status" -eq "$EXPIRED" ]]; then
            printf 'TIMEOUT\t%s\tstage0 compile; log=%s\n' "$name" "$COMPILE_LOG"
        elif [[ "$compile_status" -gt 125 ]] || grep -Eq '^(panic: |fatal error: |Stage0 provenance mismatch:|Stage0 oracle binary is stale|build incomplete:|error: open .+: no such file or directory)' "$COMPILE_LOG"; then
            printf 'ORACLE_FAILURE\t%s\tstage0 compile exit=%s; log=%s\n' "$name" "$compile_status" "$COMPILE_LOG"
        else
            oracle_refuses "$name" "$src" "stage0 compile exit=$compile_status; log=$COMPILE_LOG"
        fi
        return 0
    fi
    # The Stage0 program's exit code may be remembered (test/parity/shared/stage0_run_cache.sh);
    # it is linked and run only when it is not, or when Stage1 disagrees with it.
    local run_key="" s0_rc s0_rc2="" s0_linked=0 s0_remembered=0
    [[ "$CORPUS_MODE" == check ]] && stage0_run_cache_enabled && run_key="$(stage0_run_cache_key "$work/s0.o")"
    if [[ -n "$run_key" ]] && s0_rc="$(stage0_run_cache_get "$run_key")"; then
        s0_remembered=1
    else
        if ! link_program "$work/s0" "$work/s0.o"; then
            oracle_refuses "$name" "$src" "the Stage0 object does not link"
            return 0
        fi
        s0_linked=1
        RUN "$work/s0"; s0_rc=$BOUNDED_STATUS
    fi
    if [ "$s0_rc" -eq "$EXPIRED" ]; then
        printf 'TIMEOUT\t%s\tstage0 run; executable=%s\n' "$name" "$work/s0"
        return 0
    fi
    # The oracle's own program outgrowing the limit leaves nothing to compare with.
    if [ "$s0_rc" -eq "$OVER_MEMORY" ]; then
        oracle_refuses "$name" "$src" "stage0 run used over $RUN_MAX_RSS_KB KB; executable=$work/s0"
        return 0
    fi
    if [[ "$CORPUS_MODE" != check ]]; then
        printf 'ANSWER\t%s\t%s\t%s\n' "$name" "$s0_rc" "$src"
        return 0
    fi
    # ---- stage1. A compile or link failure is the ACCEPTANCE gap, not a wrong answer:
    # a declined function is dropped, so the link fails with an undefined symbol.
    build_with_stage1 "$name" "$src" "$work" || return 0
    RUN "$work/s1"; local s1_rc=$BOUNDED_STATUS
    # A disagreement must REPRODUCE before it counts (nondeterministic concurrency smokes in
    # stage0's tree; a stage1 run that timed out under load). Re-running only on
    # disagreement keeps the happy path at one run per compiler.
    if [ "$s0_rc" != "$s1_rc" ]; then
        if [ "$s0_linked" -eq 0 ] && ! link_program "$work/s0" "$work/s0.o"; then
            printf 'SKIP\t%s\t(remembered Stage0 program no longer links)\n' "$name"; return 0
        fi
        RUN "$work/s0"; local s0_rc2=$BOUNDED_STATUS
        RUN "$work/s1"; local s1_rc2=$BOUNDED_STATUS
        if [ "$s1_rc2" -eq "$EXPIRED" ]; then
            RUN_LONG "$work/s1"; s1_rc2=$BOUNDED_STATUS
            if [ "$s1_rc2" -eq "$EXPIRED" ]; then
                printf 'TIMEOUT\t%s\tstage1 run; executable=%s\n' "$name" "$work/s1"
                return 0
            fi
        fi
        if [ "$s1_rc" -eq "$EXPIRED" ]; then s1_rc=$s1_rc2; fi
        # Only an UNSTABLE ORACLE justifies a skip. An unstable STAGE1 is a stage1 defect
        # (an intermittent segfault is worse than a steady wrong answer, not a reason to
        # look away): it is reported as a MISMATCH unless triaged in KNOWN_INTERMITTENT.
        if [ "$s0_rc2" -eq "$EXPIRED" ]; then
            printf 'TIMEOUT\t%s\tstage0 repeat run; executable=%s\n' "$name" "$work/s0"
            return 0
        fi
        if [ "$s0_rc" != "$s0_rc2" ]; then
            [[ -n "$run_key" ]] && stage0_run_cache_mark_unstable "$run_key"
            printf 'FLAKY\t%s\t(oracle nondeterministic: stage0 %s/%s)\n' "$name" "$s0_rc" "$s0_rc2"; return 0
        fi
        if [ "$s1_rc" != "$s1_rc2" ] && [[ -n "$run_key" ]]; then
            stage0_run_cache_mark_unstable "$run_key"
        fi
        if [ "$s1_rc" != "$s1_rc2" ] && printf '%s\n' ${KNOWN_INTERMITTENT[@]+"${KNOWN_INTERMITTENT[@]}"} | grep -x "$name" >/dev/null; then
            printf 'INTERMITTENT\t%s\t(stage0 %s, stage1 %s/%s)\n' "$name" "$s0_rc" "$s1_rc" "$s1_rc2"; return 0
        fi
        if [ "$s1_rc" != "$s1_rc2" ]; then
            printf 'MISMATCH\t%s\t%s\n' "$name" "$(printf '%-44s stage0=%-4s stage1=%s/%s (INTERMITTENT)  %s' "$name" "$s0_rc" "$(outcome_label "$s1_rc")" "$(outcome_label "$s1_rc2")" "$src")"; return 0
        fi
        s0_rc=$s0_rc2; s1_rc=$s1_rc2
    fi
    if [ "$s0_rc" -eq "$s1_rc" ]; then
        # Remember only a first-run agreement of both compilers on a fresh Stage0 run.
        if [[ -n "$run_key" && "$s0_remembered" -eq 0 && -z "${s0_rc2:-}" ]]; then
            stage0_run_cache_put "$run_key" "$s0_rc"
        fi
        printf 'MATCH\t%s\t\n' "$name"
    else
        printf 'MISMATCH\t%s\t%s\n' "$name" "$(printf '%-44s stage0=%-4s stage1=%-4s  %s' "$name" "$s0_rc" "$(outcome_label "$s1_rc")" "$src")"
    fi
}

if [[ "${1:-}" == "--batch" || "${1:-}" == "--one" ]]; then
    # /dev/null on stdin belongs on the WORKER, never on xargs: `... | xargs ... </dev/null`
    # replaces the pipe with an empty stream and xargs runs the worker once with no program.
    exec </dev/null
    shift 2
    for source_file in "$@"; do
        result_file="$(mktemp "$WORK/res/r.XXXXXX")" || exit 2
        one_program "$source_file" > "$result_file" || exit 2
    done
    exit 0
fi

source "$ROOT/test/parity/shared/host_jobs.sh"
JOBS="${ELISA_CORPUS_JOBS:-${ELISA_JOBS:-$(elisa_host_jobs)}}"
# Up to 8 programs per worker start, fewer when a shard is small, so every worker gets some.
batch=$(( ($(wc -l < "$WORK/programs.txt") + JOBS - 1) / JOBS ))
(( batch > 8 )) && batch=8
(( batch < 1 )) && batch=1
mkdir -p "$WORK/res"
# Workers get /dev/null on stdin (a compiled program that reads input must not drain the
# list) and the corpus as NUL-separated arguments (paths contain spaces).
tr '\n' '\0' < "$WORK/programs.txt" \
  | xargs -0 -P "$JOBS" -n "$batch" env ELISACORE_BIN="$ELISACORE_BIN" ELISA_STAGE1_BIN="$STAGE1" ELISA_RUNTIME_OBJ="$RUNTIME_OBJ" ELISA_CORE="$ELISA_CORE" LLVM_CONFIG="$LLVM_CONFIG" \
      bash "$0" --batch "$WORK"

dispatch_status=$?
freshness_status=0
compiler_freshness_bracket_close || freshness_status=$?

# Reduce: one line per program, deterministic order.
# A work dir that vanished mid-run (an outside cleanup of TMPDIR) leaves nothing to count.
# Stop here: macOS bash 3.2 exits 0 when `set -u` fires after an arithmetic syntax error,
# so counting empty strings below would turn the lost run into a silent pass.
if ! { cat "$WORK/res"/r.* 2>/dev/null | sort > "$WORK/results.txt"; } || [ ! -f "$WORK/results.txt" ]; then
    echo "differential corpus INCONCLUSIVE: the work directory $WORK disappeared during the run" >&2
    exit 1
fi
count_kind() { grep -c "^$1"$'\t' "$WORK/results.txt" 2>/dev/null || true; }
list_kind() { awk -F'\t' -v kind="$1" '$1 == kind {print "  " $2 " " $3}' "$WORK/results.txt" >&2; }
match="$(count_kind MATCH)"; mismatch="$(count_kind MISMATCH)"; declined="$(count_kind DECLINED)"
skipped="$(count_kind SKIP)"; flaky="$(count_kind FLAKY)"; intermittent="$(count_kind INTERMITTENT)"
timed_out="$(count_kind TIMEOUT)"; oracle_failures="$(count_kind ORACLE_FAILURE)"
answered="$(count_kind ANSWER)"
total=$((match + mismatch + declined + skipped + flaky + intermittent + timed_out + oracle_failures + answered))

rc=0
expected="$(wc -l < "$WORK/programs.txt")"
if [[ "$dispatch_status" -ne 0 || "$total" -ne "$expected" || "$expected" -eq 0 ]]; then
    echo "differential corpus INCONCLUSIVE: recorded $total of $((expected)) verdicts (dispatch exit $dispatch_status)" >&2
    rc=1
fi
if [ "$freshness_status" -ne 0 ]; then
    echo "differential corpus INCONCLUSIVE: a compiler was stale or replaced by the end of the run" >&2
    rc=1
fi
if [ "$timed_out" -gt 0 ]; then
    echo "differential corpus INCONCLUSIVE: $timed_out compile or execution timeouts; no parity qualification" >&2
    list_kind TIMEOUT
    rc=1
fi
if [ "$oracle_failures" -gt 0 ]; then
    echo "differential corpus INCONCLUSIVE: $oracle_failures Stage0 compiler failures" >&2
    list_kind ORACLE_FAILURE
    rc=1
fi
if [ "$VERBOSE" -eq 1 ] && [ -s "$WORK/compile_times" ]; then
    echo "slowest compiles (wall seconds, compiler, program):" >&2
    sort -rn "$WORK/compile_times" | head -12 >&2
fi

if [[ "$CORPUS_MODE" != check ]]; then
    [ "$rc" -eq 0 ] || exit "$rc"
    python3 "$ROOT/test/parity/driver_and_tooling/whole_program_oracles/corpus_oracle.py" \
        settle "$ROOT" "$ELISA_CORE" "$ORACLE_TABLE" "$CORPUS_MODE" "$WORK"
    exit $?
fi

echo "differential corpus: $total programs — $match match, $mismatch MISMATCH, $declined declined, $skipped skipped; $left_out recorded as refused by Stage0 and left out" >&2
if [ "$mismatch" -gt 0 ]; then
    echo "differential corpus FAILED: $mismatch program(s) compute a different answer under Stage1:" >&2
    awk -F'\t' '$1 == "MISMATCH" {print "  " $3}' "$WORK/results.txt" >&2
    rc=1
fi
if [ "$declined" -gt 0 ]; then
    echo "differential corpus FAILED: Stage1 declines $declined program(s) that Stage0 builds:" >&2
    list_kind DECLINED
    rc=1
fi
if [ "$skipped" -gt 0 ]; then
    echo "differential corpus FAILED: Stage0 does not build $skipped program(s). Repair them, or record them as refused (--record):" >&2
    list_kind SKIP
    rc=1
fi
# Reported and not failed: a program whose own answer changes from run to run arbitrates nothing.
if [ "$flaky" -gt 0 ]; then
    echo "differential corpus: $flaky program(s) give Stage0 a different answer on each run:" >&2
    list_kind FLAKY
fi
if [ "$intermittent" -gt 0 ]; then
    echo "differential corpus: known intermittent Stage1 failures, still open:" >&2
    list_kind INTERMITTENT
fi
[ "$rc" -eq 0 ] && echo "differential corpus OK: $match match, 0 mismatches, 0 declined" >&2
exit "$rc"
