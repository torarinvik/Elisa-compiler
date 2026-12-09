#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/process_rss.sh"  # resident memory of a running program
# BEHAVIOURAL differential: compile a corpus of real programs with BOTH compilers, RUN
# both, and require the same exit code.
#
# Every other parity check asks whether stage1 ACCEPTS what stage0 accepts. None of them
# ask whether it computes the SAME ANSWER. That gap is not theoretical: `.uintptr()` on a
# ref returned the pointee instead of the address, so `&a[0]` and `&a[4]` compared equal —
# no decline, no link error, a fully green 132-check gate, and a byte-identical gen3
# fixpoint, because the compiler's own source only ever takes `&xs[0]`. A construct the
# compiler uses only in its degenerate form is invisible to self-hosting.
#
# Outcomes per program:
#   MATCH     both compiled, linked, ran, same exit code                — the good case
#   MISMATCH  both ran, DIFFERENT exit codes                            — a silent miscompile
#   DECLINED  stage0 built it, stage1 could not compile or link it      — the acceptance gap
#   SKIP      stage0 could not compile or link it                     — not a parity signal
#
# MISMATCH is ratcheted at zero: a wrong answer is worse than a decline, because a decline
# is loud (an undefined symbol at link) and a wrong answer is not. DECLINED is ratcheted
# separately and is expected to fall as backend coverage grows.
#
#   Usage: test/parity/driver_and_tooling/whole_program_oracles/differential_corpus.sh [--verbose]
#
#   --verbose also lists the slowest compiles, by wall seconds, with the compiler that ran them.
#
# PARALLEL: every program is independent, so the per-program work runs under `xargs -P`
# (ELISA_CORPUS_JOBS, else the gate's fair share ELISA_JOBS, else the core count). The script
# re-enters itself as `--batch <work> <src>...` for small batches. The parent verifies
# compiler provenance before and after the run; each worker writes one result file per
# program under $WORK/res. Nothing is shared between workers but the read-only compilers.
#
# gate-shards: 8 — the gate runs this corpus as 8 checks (more on a wide pool), each over its
# share of the programs (test/parity/shared/gate_runner/gate_shard.sh). The ratchet holds per
# shard: no shard may show a mismatch, and the decline baseline is zero.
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
BASELINE="$ROOT/test/fixtures/differential_corpus.baseline"
ELISA_CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
VERBOSE=0
[[ "${1:-}" == "--verbose" ]] && VERBOSE=1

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

# A program that loops forever is a FAILURE, not a hang: bound every run. Compilation is
# bounded too — a backend that diverges would otherwise stall the gate.
# A 124 is retried with a wider budget before it is believed: on a loaded host a paging
# stall can hold a fresh process in dyld past ten seconds, and a 124 on ONE side of the
# comparison fabricates a MISMATCH (observed: 3 mismatches in one run, 8 in the next, for
# an identical product). A genuine runaway expires both times and still fails.
# ELISA_CORPUS_TIMEOUT_SCALE multiplies every budget below (integer, default 1). The budgets
# were tuned on the reference macOS host; on a 4 vCPU Linux container stage0 alone needs
# ~100 s for the easm_* programs, so whether they land in "declined" or "skipped (stage0
# could not arbitrate)" depended on how loaded the host was. Scale, don't loosen per program.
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
# Last resort for a program that expired BOTH budgets while the other compiler answered: on a
# host running several gates at once the thread/pool fixtures need more than 30 s of wall for
# work they do in two seconds idle, and a 124 on one side then reads as `stage0=42 stage1=124`
# — a fabricated MISMATCH (8 of them in one loaded run, none on a quiet host). A real runaway
# expires this budget too and is still reported.
RUN_LONG() {
    bounded_program "$LONG_TIMEOUT" "$@" >/dev/null 2>&1 </dev/null
}
COMPILE_TIMEOUT=$((60 * CORPUS_TIMEOUT_SCALE))
# …and the same rule for COMPILING. A compile that expires is not a DECLINE — the classifier
# below reads a nonzero exit as "stage1 dropped a function", so on a loaded host a slow
# compile was filed as a language gap (5 spurious declines against a baseline of 0 in one
# run; the same corpus on a quiet host declined only the known `lmut_threading_value`).
# Every labelled compile appends its wall seconds to $WORK/compile_times, so a verbose run
# can name the programs whose compiles needed the long budget.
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

# Link an object into a runnable program. THREE recipes, tried in order, because the plain
# one silently cost this check SIX programs — counted as "stage0 could not arbitrate" when
# the truth was that the LINK LINE was wrong, and among them `emit_obj` and `emit_native`,
# the compiler-driver programs, i.e. the most valuable answers in the corpus to compare.
#
#   1. object + runtime — the ordinary program.
#   2. object ALONE — a program that INCLUDES the std defines the runtime itself, so adding
#      the object duplicates every symbol ("duplicate symbol '_perm_arena'"). This is how
#      test/parity/shared/build_parse_report.sh has always linked parse_report.
#   3. object + runtime + libLLVM — a program that drives the backend calls LLVM-C directly
#      (`_LLVMAddFunction`, `_LLVMArrayType`, …), exactly as scripts/stage1_build_support/self_host_gen2.sh links.
#
# Both compilers go through this same function, so whichever recipe wins is the same for
# each and the comparison stays fair.
LLVM_CONFIG="${LLVM_CONFIG:-$ELISA_LLVM_BIN_DIR/llvm-config}"
LLVM_LIBDIR="$("$LLVM_CONFIG" --libdir 2>/dev/null || true)"
#
# On Linux the gate's clang shim (tools/linux_shim/clang) links with
# --unresolved-symbols=ignore-all, so recipe 2 "succeeds" for a program that includes the
# runtime prelude but still calls a runtime-only helper (ctx_string_view_index, ...): the
# call goes to address 0 and the ORACLE segfaults (stage0=139), which read as 20 stage1
# MISMATCHes on the gate box. On macOS the same link fails and the program is a SKIP. So a
# Linux link is refused when the executable leaves unresolved a symbol the RUNTIME defines:
# the runtime was needed and is missing. Other unresolved names stay accepted, as Apple ld
# with -dead_strip accepts them: an extern referenced only from dead code (the
# opaque_extern_field fixtures, guest_overlay_source_smoke) survives GNU --gc-sections as a
# reference but is never called.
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

# Programs with a TRIAGED intermittent stage1 failure. Each must have a recorded
# reproducer; see memory/stage1-intermittent-segfault.md. Empty is the goal.
#
# EMPTY as of the `[@r]` arena-threading fix: `easm_lockstep_parse_smoke` was the only entry,
# and it was a use-after-free of a munmap'd region (0/400 after the fix, 13/400 before).
# Do not add an entry here without a REPRODUCER. The way that one was finally caught was to
# make the failure deterministic rather than to run it more times: patch `free_region` in
# elisacore_std/arena.elisa to `mprotect(addr, size, 0)` instead of `munmap`, rebuild the
# runtime object, and every use-after-free faults on the spot with a usable lldb backtrace
# (stage0 0/40, stage1 40/40). Worth reaching for first next time.
KNOWN_INTERMITTENT=()


# The corpus: every .elisa in the stage1 tree with a top-level `main`. Excludes build
# outputs and the vendored runtime (compiled as a unit elsewhere, not as a program).
# (a while-read loop, not `mapfile`: the system bash here is 3.2, which lacks it)
# -print0/-0 is REQUIRED: the repo path contains spaces, and plain xargs split on them,
# silently yielding an EMPTY corpus and a green "0 programs" run.
# stage0's own tree is included when present: it is far larger than this repo's fixtures
# and exercises constructs stage1's source never uses — which is exactly where a
# degenerate-form blind spot like the `.uintptr()` bug hides. Self-filtering: anything
# stage0 cannot build and run is skipped, so scratch files cost nothing but time.
# An ARRAY, not a space-joined string: these paths contain spaces, and word-splitting a
# joined string yields nonexistent directories and a silent EMPTY corpus.
CORPUS_DIRS=("$ROOT/test")
[ -d "$ELISA_CORE" ] && CORPUS_DIRS+=("$ELISA_CORE")

# `$ELISA_CORE/repro/` is EXCLUDED. It holds minimal BUG DEMONSTRATIONS, most of
# them curated because stage1 does NOT agree with stage0 -- that is what the file
# is for. Sweeping them in asks a ratchet whose whole premise is "stage1 matches
# stage0" to enforce that over the one directory guaranteed to violate it, so
# every repro filed broke the gate. That punishes filing repros, which is exactly
# backwards.
#
# Measured before the exclusion: 145 programs, 1 MISMATCH and 11 declines, and
# ALL TWELVE were repro/ files. The mismatch was
# nw_json_hex_escape_literal_stage1, whose own header predicts "stage0: exit 4 /
# stage1: exit 14" -- the corpus was rediscovering a bug that was already written
# down, and failing the gate to report it.
#
# A repro that declines is a FILED BUG, not a regression. The ratchet's job is to
# catch regressions in ordinary programs; repros are tracked by their own files.
# A file carrying the header `# corpus: deliberate-decline` is EXCLUDED: it is a program
# stage0 compiles that stage1 REFUSES on purpose, with its own smoke asserting the refusal
# (assert_by_min_i64: stage0 proves `0 - MIN_I64 > 0` by wrapping; stage1 declines the
# overflowing extremum). The marker keeps the reason next to the program.
#
# `*.neg.elisa` is EXCLUDED too (2026-09-05). A negative fixture that stage0 ACCEPTS is,
# by construction, a place where stage1 is deliberately STRICTER (the effect-row `::` rule,
# for instance) and a dedicated smoke asserts the rejection with its message. Counting it
# here as a "decline" put three such fixtures on this ratchet the day they were written.
#
# `*.xfail.elisa` is EXCLUDED for the same reason as repro/, and it is the same mistake in a
# different costume. test/differential/cases/ names a case `*.xfail.elisa` when the
# divergence is already known, documented in the file's own header, and not yet fixed --
# the sibling runner (test/differential/run_differential.sh) reports it as XFAIL and fails
# the day it starts AGREEING, so the gap stays visible without a red suite. This gate scans
# the same directory with its own ratchet, so an xfail landed here as an unexplained
# MISMATCH: two harnesses over one corpus, disagreeing about what a known gap means. A
# documented divergence is a filed bug, not a regression.
if [[ "${1:-}" != "--batch" && "${1:-}" != "--one" ]]; then
    # Build output may contain entire stale compiler snapshots, including compiler
    # sources. They are not corpus inputs and must not be rebuilt as test programs.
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
    gate_shard_lines < "$WORK/all_programs.txt" > "$WORK/programs.txt"
    if [[ "$corpus_size" -gt 0 && ! -s "$WORK/programs.txt" ]]; then
        gate_shard_nothing_to_do "differential corpus" "$corpus_size"
    fi
fi

# ---- one program (worker mode). Prints exactly one line: KIND<TAB>name<TAB>detail
one_program() {
    local src="$1" name work
    name="$(basename "$src" .elisa)"
    # A private work dir per program: two corpus files may share a basename.
    work="$(mktemp -d "$WORK/p.XXXXXX")"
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
            printf 'SKIP\t%s\tstage0 compile exit=%s; log=%s\n' "$name" "$compile_status" "$COMPILE_LOG"
        fi
        return 0
    fi
    # The Stage0 program's exit code may be remembered (test/parity/shared/stage0_run_cache.sh);
    # it is linked and run only when it is not, or when Stage1 disagrees with it.
    local run_key="" s0_rc s0_rc2="" s0_linked=0 s0_remembered=0
    stage0_run_cache_enabled && run_key="$(stage0_run_cache_key "$work/s0.o")"
    if [[ -n "$run_key" ]] && s0_rc="$(stage0_run_cache_get "$run_key")"; then
        s0_remembered=1
    else
        if ! link_program "$work/s0" "$work/s0.o"; then printf 'SKIP\t%s\t\n' "$name"; return 0; fi
        s0_linked=1
        RUN "$work/s0"; s0_rc=$BOUNDED_STATUS
    fi
    if [ "$s0_rc" -eq "$EXPIRED" ]; then
        printf 'TIMEOUT\t%s\tstage0 run; executable=%s\n' "$name" "$work/s0"
        return 0
    fi
    # The oracle's own program outgrowing the limit leaves nothing to compare with.
    if [ "$s0_rc" -eq "$OVER_MEMORY" ]; then
        printf 'SKIP\t%s\tstage0 run used over %s KB; executable=%s\n' "$name" "$RUN_MAX_RSS_KB" "$work/s0"
        return 0
    fi
    # ---- stage1. A compile or link failure is the ACCEPTANCE gap, not a wrong answer:
    # a declined function is dropped, so the link fails with an undefined symbol.
    COMPILE_LOG="$work/stage1.compile.log"
    COMPILE_LABEL="stage1 $src"
    if COMPILE env ELISA_STAGE1_BIN="$STAGE1" bash "$ROOT/scripts/elisac_stage1.sh" \
            -o "$work/s1.o" "$src"; then
        :
    else
        compile_status=$BOUNDED_STATUS
        if [[ "$compile_status" -eq "$EXPIRED" ]]; then
            printf 'TIMEOUT\t%s\tstage1 compile; log=%s\n' "$name" "$COMPILE_LOG"
        else
            printf 'DECLINED\t%s\t(compile exit=%s; log=%s)\n' "$name" "$compile_status" "$COMPILE_LOG"
        fi
        return 0
    fi
    if ! link_program "$work/s1" "$work/s1.o"; then
        printf 'DECLINED\t%s\t(link: a declined function was dropped)\n' "$name"; return 0
    fi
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
match="$(count_kind MATCH)"; mismatch="$(count_kind MISMATCH)"; declined="$(count_kind DECLINED)"
skipped=$(( $(count_kind SKIP) + $(count_kind FLAKY) )); intermittent="$(count_kind INTERMITTENT)"
awk -F'\t' '$1=="MISMATCH"{print $3}' "$WORK/results.txt" > "$WORK/mismatches.txt"
awk -F'\t' '$1=="DECLINED"{print $2" "$3}' "$WORK/results.txt" > "$WORK/declines.txt"
awk -F'\t' '$1=="FLAKY"{print $2" "$3}' "$WORK/results.txt" > "$WORK/flaky.txt"
awk -F'\t' '$1=="INTERMITTENT"{print $2" "$3}' "$WORK/results.txt" > "$WORK/intermittent.txt"

timed_out="$(count_kind TIMEOUT)"
oracle_failures="$(count_kind ORACLE_FAILURE)"
total=$((match + mismatch + declined + skipped + intermittent + timed_out + oracle_failures))
echo "differential corpus: $total programs — $match match, $mismatch MISMATCH, $declined declined, $skipped skipped (stage0 could not arbitrate)" >&2

if [ "$mismatch" -gt 0 ]; then
    echo "SILENT MISCOMPILES — both compilers ran the program, answers differ:" >&2
    cat "$WORK/mismatches.txt" >&2
fi
# Always surfaced, not gated on VERBOSE: a program that quietly stopped arbitrating is
# coverage silently lost, which is exactly the failure mode this harness exists to avoid.
if [ -s "$WORK/intermittent.txt" ]; then
    echo "KNOWN INTERMITTENT stage1 FAILURES (triaged, still open — must shrink to zero):" >&2
    cat "$WORK/intermittent.txt" >&2
fi
if [ -s "$WORK/flaky.txt" ]; then
    echo "NONDETERMINISTIC (skipped — cannot arbitrate):" >&2
    cat "$WORK/flaky.txt" >&2
fi
if [ "$declined" -gt 0 ]; then
    echo "declined by stage1:" >&2
    cat "$WORK/declines.txt" >&2
fi
if [ "$VERBOSE" -eq 1 ] && [ -s "$WORK/compile_times" ]; then
    echo "slowest compiles (wall seconds, compiler, program):" >&2
    sort -rn "$WORK/compile_times" | head -12 >&2
fi

# Ratchet. MISMATCH must be 0 — a wrong answer is never acceptable. DECLINED rides a
# baseline that should only ever fall.
#
# The baseline is 1, and that entry is NAMED so it cannot drift into a dumping ground:
#   regular_enum_values — the DELIBERATE policy decline. stage0 lowers a bare `x = v` to a
#     shadowing declaration, so `while i < 3: i = i + 1` compiles into an INFINITE LOOP with
#     no diagnostic; stage1 refuses. Modelling it faithfully would recover one corpus program
#     and reproduce the infinite loop. Recorded in docs/ and memory/stage1-parity-status.
#
# emit_obj_debug_ir was the other entry and is CLOSED: it needed three separate fixes, each
# hidden behind the last — the exact-overload wrong answer (160e4c1), the const-enum extern
# parameter (418be1a), and two externs sharing one C symbol being LLVM-uniquified.
allowed_declines=0
[ -f "$BASELINE" ] && allowed_declines="$(tr -d '[:space:]' < "$BASELINE")"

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
    awk -F'\t' '$1=="TIMEOUT"{print $2" "$3}' "$WORK/results.txt" >&2
    rc=1
fi
if [ "$oracle_failures" -gt 0 ]; then
    echo "differential corpus INCONCLUSIVE: $oracle_failures Stage0 compiler failures" >&2
    awk -F'\t' '$1=="ORACLE_FAILURE"{print $2" "$3}' "$WORK/results.txt" >&2
    rc=1
fi
if [ "$mismatch" -gt 0 ]; then
    echo "differential corpus FAILED: $mismatch program(s) produce a DIFFERENT ANSWER under stage1" >&2
    rc=1
fi
if [ "$declined" -gt "$allowed_declines" ]; then
    echo "differential corpus FAILED: $declined declines exceeds baseline $allowed_declines" >&2
    echo "  (see test/fixtures/differential_corpus.baseline)" >&2
    rc=1
fi
if [ "$declined" -lt "$allowed_declines" ] && gate_shard_is_whole; then
    echo "differential corpus: IMPROVED to $declined declines (baseline $allowed_declines) — commit it: echo $declined > $BASELINE" >&2
fi
[ "$rc" -eq 0 ] && echo "differential corpus OK: $match match, 0 mismatches, $declined declined (baseline $allowed_declines)" >&2
exit "$rc"
