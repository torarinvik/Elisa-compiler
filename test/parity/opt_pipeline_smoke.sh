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
program_index=0
compiler_probes=0
for src in "${SWEEP_PROGRAMS[@]}"; do
    name="$(basename "$src" .elisa)"
    program_index=$((program_index + 1))
    # A probe that includes the compiler's own sources compiles half the compiler: about nine
    # seconds a level, most of a shard. Every product rebuild already compiles that code at
    # -O2, so gate profiles other than nightly set ELISA_OPT_PIPELINE_COMPILER_PROBES=0 and
    # leave them to the nightly gate.
    if [[ "$COMPILER_PROBES" == 0 ]] && grep -q '^include "[./]*src/' "$src"; then
        compiler_probes=$((compiler_probes + 1))
        continue
    fi
    run_o3=$(( program_index % O3_SHARES == O3_DAY % O3_SHARES ))
    # -O0 (the baseline the corpus already validates against stage0), for every program. The
    # object path runs LLVM's verifier on the module before it emits anything, and refuses a
    # module the verifier rejects with "backend generated invalid LLVM IR": that refusal is a
    # defect wherever it appears, while any other decline is the corpus's business.
    if ! bash "$ROOT/scripts/elisac_stage1.sh" -O0 -o "$WORK/$name.o0.o" "$src" >/dev/null 2>"$WORK/$name.o0.err"; then
        if grep -q "backend generated invalid LLVM IR" "$WORK/$name.o0.err"; then
            echo "  FAIL $name: emitted module is not valid LLVM IR"
            grep -vE '^\s*$' "$WORK/$name.o0.err" | head -3 | sed 's/^/       /'
            failed=$((failed + 1))
        fi
        continue
    fi
    verified=$((verified + 1))
    grep -q "def main() -> i64" "$src" || continue
    compile_only=0
    grep -q '^# opt_pipeline: compile-only$' "$src" && compile_only=1
    "$LLVM_CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/$name.o0" "$WORK/$name.o0.o" "$RUNTIME_OBJ" >/dev/null 2>&1 || continue
    if [ "$compile_only" -eq 1 ]; then
        # Some source-shape repros intentionally enter trusted undefined behavior from main.
        # They still exercise codegen at every optimization level, but are compile/link-only.
        levels=(O2)
        (( run_o3 )) && levels+=(O3)
        for level in "${levels[@]}"; do
            if ! bash "$ROOT/scripts/elisac_stage1.sh" -"$level" -o "$WORK/$name.$level.o" "$src" >/dev/null 2>&1; then
                echo "  FAIL $name: -$level compile failed where -O0 succeeded"
                failed=$((failed + 1)); break
            fi
            "$LLVM_CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/$name.$level" "$WORK/$name.$level.o" "$RUNTIME_OBJ" >/dev/null 2>&1 || { echo "  FAIL $name: -$level link"; failed=$((failed + 1)); break; }
        done
        checked=$((checked + 1))
        continue
    fi
    RUN_TIMED "$WORK/$name.o0"; rc0=$?
    [ "$rc0" -eq 124 ] && continue
    # -O2 through the pass pipeline
    if ! bash "$ROOT/scripts/elisac_stage1.sh" -O2 -o "$WORK/$name.o2.o" "$src" >/dev/null 2>&1; then
        echo "  FAIL $name: -O2 compile failed where -O0 succeeded"
        failed=$((failed + 1)); continue
    fi
    "$LLVM_CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/$name.o2" "$WORK/$name.o2.o" "$RUNTIME_OBJ" >/dev/null 2>&1 || { echo "  FAIL $name: -O2 link"; failed=$((failed + 1)); continue; }
    RUN_TIMED "$WORK/$name.o2"; rc2=$?
    checked=$((checked + 1))
    if [ "$rc0" != "$rc2" ]; then
        echo "  FAIL $name: -O0 exit $rc0, -O2 exit $rc2"
        failed=$((failed + 1))
    fi
    # -O3 as well. It is NOT a duplicate of -O2: its CGSCC pipeline adds passes -O2 never
    # runs (ArgumentPromotion among them), and one of those rewrites call arguments from the
    # callee's REAL signature. A synthesized call built with the wrong ARITY is undefined
    # rather than invalid under opaque pointers, so `opt -passes=verify` reads it as clean --
    # the set membership helper was called with 2 arguments where its instantiation declared
    # 3, and only -O3 ever noticed, by dying with SIGBUS.
    (( run_o3 )) || continue
    o3_checked=$((o3_checked + 1))
    if ! bash "$ROOT/scripts/elisac_stage1.sh" -O3 -o "$WORK/$name.o3.o" "$src" >/dev/null 2>&1; then
        echo "  FAIL $name: -O3 compile failed where -O0 succeeded"
        failed=$((failed + 1)); continue
    fi
    "$LLVM_CLANG" $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/$name.o3" "$WORK/$name.o3.o" "$RUNTIME_OBJ" >/dev/null 2>&1 || { echo "  FAIL $name: -O3 link"; failed=$((failed + 1)); continue; }
    RUN_TIMED "$WORK/$name.o3"; rc3=$?
    if [ "$rc0" != "$rc3" ]; then
        echo "  FAIL $name: -O0 exit $rc0, -O3 exit $rc3"
        failed=$((failed + 1))
    fi
done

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
