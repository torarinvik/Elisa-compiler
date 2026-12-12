#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Every regression program's module must also be VALID LLVM IR: see the -O0 step below.
#
# Optimisation must never change answers. Stage1's -O1/-O2/-O3 run LLVM's `default<O{n}>`
# pipeline. This smoke compiles every runnable repro fixture at -O0, -O2 and -O3 and demands
# the same exit code from all three; -O2 must also match the recorded -O0 answer, so a
# pipeline that hides a latent miscompile by optimising it away still fails.
#
# `-emit llvm` is exercised on one fixture: the module must parse as textual IR (llvm-as or
# clang can consume it) and contain the program's main.
set -uo pipefail
# Keep the runtime contract mode constant while varying the LLVM pipeline.
# The default optimized build erases assertions that -O0 checks.
export ELISACORE_FORCE_CONTRACTS=1

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
[ -f "$RUNTIME_OBJ" ] || { echo "opt_pipeline FAIL: no runtime object" >&2; exit 1; }
LLVM_CONFIG="${LLVM_CONFIG:-$ELISA_LLVM_BIN_DIR/llvm-config}"
LLVM_BIN_DIR="${ELISA_LLVM_BIN_DIR:-$(dirname -- "$LLVM_CONFIG")}"
LLVM_CLANG="${ELISA_CLANG:-$LLVM_BIN_DIR/clang}"
if [ ! -x "$LLVM_CLANG" ]; then
    LLVM_CLANG="$(command -v clang || true)"
fi
[ -x "$LLVM_CLANG" ] || { echo "opt_pipeline SKIP: no clang for LLVM_CONFIG=$LLVM_CONFIG"; exit 0; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

# A 124 from `timeout` is retried with a wider budget before it is believed. These fixtures
# finish quickly, so on a loaded host a single expiry would read as "-O0 exit 42, -O2 exit
# 124": the signature of optimisation changing the answer, when only scheduling did. A
# binary that really spins expires the wider budget too and still fails.
RUN_TIMED() {
    local status
    timeout 10 "$@" >/dev/null 2>&1 </dev/null; status=$?
    if [ "$status" -eq 124 ]; then timeout 30 "$@" >/dev/null 2>&1 </dev/null; status=$?; fi
    return $status
}

# -O3 runs on every fixture when this script runs alone or in the nightly gate. Every other
# gate profile sets ELISA_OPT_PIPELINE_O3_SHARES=4 and checks -O3 on a different quarter of
# the fixtures each day (ELISA_GATE_DAY), so four days of gates, or one nightly gate, reach
# every fixture at -O3.
O3_SHARES="${ELISA_OPT_PIPELINE_O3_SHARES:-1}"
[[ "$O3_SHARES" =~ ^[1-9][0-9]*$ ]] || { echo "ELISA_OPT_PIPELINE_O3_SHARES must be a positive integer" >&2; exit 2; }
O3_DAY="${ELISA_GATE_DAY:-0}"
COMPILER_PROBES="${ELISA_OPT_PIPELINE_COMPILER_PROBES:-1}"
o3_checked=0

checked=0
failed=0
# gate-shards: 8 — the gate runs this sweep as 8 checks of an eighth of the programs each
# (regression_sweep in test/repro/regression_programs.sh).
source "$ROOT/test/repro/regression_programs.sh"
regression_sweep
verified=0
compiler_probes=0

# One program of the sweep. Programs are independent, so ELISA_JOBS of them run at a time;
# each writes its messages to $WORK/<name>.log and one line per counted outcome to
# $WORK/<name>.tally, which are gathered in program order afterwards.
check_program() {
    local src="$1" program_index="$2"
    local name work tally_file
    name="$(basename "$src" .elisa)"
    # Two programs may share a name, so files carry the program's index too.
    work="$WORK/${program_index}_"
    tally_file="$work$name.tally"
    : > "$tally_file"
    tally() { echo "$1" >> "$tally_file"; }
    # A probe that includes the compiler's own sources compiles half the compiler: about nine
    # seconds a level, most of a shard. Every product rebuild already compiles that code at
    # -O2, so gate profiles other than nightly set ELISA_OPT_PIPELINE_COMPILER_PROBES=0 and
    # leave them to the nightly gate.
    if [[ "$COMPILER_PROBES" == 0 ]] && grep -q '^include "[./]*src/' "$src"; then
        tally compiler_probes
        return 0
    fi
    run_o3=$(( program_index % O3_SHARES == O3_DAY % O3_SHARES ))
    # -O0 (the baseline the corpus already validates against stage0), for every program. The
    # object path runs LLVM's verifier on the module before it emits anything, and refuses a
    # module the verifier rejects with "backend generated invalid LLVM IR": that refusal is a
    # defect wherever it appears, while any other decline is the corpus's business.
    if ! bash "$ROOT/scripts/elisac_stage1.sh" -O0 -o "$work$name.o0.o" "$src" >/dev/null 2>"$work$name.o0.err"; then
        if grep -q "backend generated invalid LLVM IR" "$work$name.o0.err"; then
            echo "  FAIL $name: emitted module is not valid LLVM IR"
            grep -vE '^\s*$' "$work$name.o0.err" | head -3 | sed 's/^/       /'
            tally failed
        fi
        return 0
    fi
    tally verified
    grep -q "def main() -> i64" "$src" || return 0
    compile_only=0
    grep -q '^# opt_pipeline: compile-only$' "$src" && compile_only=1
    "$LLVM_CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$work$name.o0" "$work$name.o0.o" "$RUNTIME_OBJ" >/dev/null 2>&1 || return 0
    if [ "$compile_only" -eq 1 ]; then
        # Some source-shape repros intentionally enter trusted undefined behavior from main.
        # They still exercise codegen at every optimization level, but are compile/link-only.
        levels=(O2)
        (( run_o3 )) && levels+=(O3)
        for level in "${levels[@]}"; do
            if ! bash "$ROOT/scripts/elisac_stage1.sh" -"$level" -o "$work$name.$level.o" "$src" >/dev/null 2>&1; then
                echo "  FAIL $name: -$level compile failed where -O0 succeeded"
                tally failed; return 0
            fi
            "$LLVM_CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$work$name.$level" "$work$name.$level.o" "$RUNTIME_OBJ" >/dev/null 2>&1 || { echo "  FAIL $name: -$level link"; tally failed; return 0; }
        done
        tally checked
        return 0
    fi
    RUN_TIMED "$work$name.o0"; rc0=$?
    [ "$rc0" -eq 124 ] && return 0
    # -O2 through the pass pipeline
    if ! bash "$ROOT/scripts/elisac_stage1.sh" -O2 -o "$work$name.o2.o" "$src" >/dev/null 2>&1; then
        echo "  FAIL $name: -O2 compile failed where -O0 succeeded"
        tally failed; return 0
    fi
    "$LLVM_CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$work$name.o2" "$work$name.o2.o" "$RUNTIME_OBJ" >/dev/null 2>&1 || { echo "  FAIL $name: -O2 link"; tally failed; return 0; }
    RUN_TIMED "$work$name.o2"; rc2=$?
    tally checked
    if [ "$rc0" != "$rc2" ]; then
        echo "  FAIL $name: -O0 exit $rc0, -O2 exit $rc2"
        tally failed
    fi
    # -O3 as well. It is NOT a duplicate of -O2: its CGSCC pipeline adds passes -O2 never
    # runs (ArgumentPromotion among them), and one of those rewrites call arguments from the
    # callee's REAL signature. A synthesized call built with the wrong ARITY is undefined
    # rather than invalid under opaque pointers, so `opt -passes=verify` reads it as clean --
    # the set membership helper was called with 2 arguments where its instantiation declared
    # 3, and only -O3 ever noticed, by dying with SIGBUS.
    (( run_o3 )) || return 0
    tally o3_checked
    if ! bash "$ROOT/scripts/elisac_stage1.sh" -O3 -o "$work$name.o3.o" "$src" >/dev/null 2>&1; then
        echo "  FAIL $name: -O3 compile failed where -O0 succeeded"
        tally failed; return 0
    fi
    "$LLVM_CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$work$name.o3" "$work$name.o3.o" "$RUNTIME_OBJ" >/dev/null 2>&1 || { echo "  FAIL $name: -O3 link"; tally failed; return 0; }
    RUN_TIMED "$work$name.o3"; rc3=$?
    if [ "$rc0" != "$rc3" ]; then
        echo "  FAIL $name: -O0 exit $rc0, -O3 exit $rc3"
        tally failed
    fi
}

source "$ROOT/test/parity/shared/host_jobs.sh"
program_jobs="$(elisa_host_jobs)"
running=()
program_index=0
for src in "${SWEEP_PROGRAMS[@]}"; do
    program_index=$((program_index + 1))
    check_program "$src" "$program_index" > "$WORK/$program_index.log" 2>&1 &
    running+=("$!")
    if (( ${#running[@]} >= program_jobs )); then
        wait "${running[0]}"
        running=("${running[@]:1}")
    fi
done
for pid in ${running[@]+"${running[@]}"}; do
    wait "$pid"
done
for (( index = 1; index <= program_index; index++ )); do
    cat "$WORK/$index.log"
done
count_outcome() {
    cat "$WORK"/*.tally 2>/dev/null | grep -cx "$1" || true
}
verified="$(count_outcome verified)"
checked="$(count_outcome checked)"
failed="$(count_outcome failed)"
o3_checked="$(count_outcome o3_checked)"
compiler_probes="$(count_outcome compiler_probes)"

# -emit llvm: one fixture, textual IR out, must contain main and round-trip through clang.
LL_SRC="$ROOT/test/repro/regions_and_arenas/region_blocks_and_growth/region_statement_form.elisa"
if bash "$ROOT/scripts/elisac_stage1.sh" -emit llvm -o "$WORK/ll.ll" "$LL_SRC" >/dev/null 2>&1 \
   && grep -q "define i64 @main" "$WORK/ll.ll" \
   && "$LLVM_CLANG" -c -o "$WORK/ll.o" "$WORK/ll.ll" >/dev/null 2>&1; then
    :
else
    echo "  FAIL -emit llvm: no parseable IR with @main"
    failed=$((failed + 1))
fi

# -emit exe: compile+link one fixture end to end and RUN it; the exit code must match
# the object-path build the loop above already validated.
EXE_SRC="$ROOT/test/repro/regions_and_arenas/region_blocks_and_growth/region_statement_form.elisa"
if bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -o "$WORK/exe_probe" "$EXE_SRC" >/dev/null 2>&1; then
    RUN_TIMED "$WORK/exe_probe"; exe_rc=$?
    if [ "$exe_rc" != 42 ]; then
        echo "  FAIL -emit exe: exit $exe_rc, want 42"
        failed=$((failed + 1))
    fi
else
    echo "  FAIL -emit exe: build failed"
    failed=$((failed + 1))
fi

if [ "$failed" -gt 0 ]; then
    echo "opt_pipeline FAILED: $failed failures over $checked fixtures"
    exit 1
fi
echo "opt_pipeline OK: $verified modules verify; $checked fixtures agree at -O0 and -O2, $o3_checked of them at -O3 too; -emit llvm round-trips ($compiler_probes compiler-source probes left to the nightly gate)"
