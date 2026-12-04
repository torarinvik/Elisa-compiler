#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Differential testing: compile every case with BOTH compiler generations, run
# both binaries, and compare.
#
# The point is behavioural divergence, not compiler crashes. stage1 bugs found
# so far all compiled cleanly and then did the wrong thing at runtime -- a
# destructor that never ran, a text global that read as null -- so comparing
# exit status against stage0 is what makes them visible.
#
# Each case is a self-contained program whose `main` returns 0 on success and a
# distinct non-zero code per failed assertion, so a divergence points at which
# assertion moved.
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
CASES="${1:-$ROOT/test/differential/cases}"

[[ -x "$STAGE0" ]] || { echo "no stage0 compiler at $STAGE0 (set ELISACORE_BIN)" >&2; exit 2; }
[[ -x "$ROOT/bin/elisac-stage1" ]] || { echo "no stage1 product; run scripts/elisac_stage1.sh --seed" >&2; exit 2; }
[[ -f "$RUNTIME" ]] || { echo "no runtime object at $RUNTIME" >&2; exit 2; }

if [[ "${1:-}" == "--one" ]]; then
  WORK="$2"; CASES="$ROOT/test/differential/cases"
else
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-differential.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fi
# The std's arena calls the profiler hooks on every allocation, so a stage0 program that
# uses collections links only with their weak fallbacks beside it. Built once per run.
HOOKS="$WORK/profiler_hooks.o"
# Hosts whose executable links ignore unresolved symbols (scripts/platform.sh) would let a
# stage0 object that needs the runtime link beside the hooks alone and crash when run. That
# one link reports them again, so such an object fails it and falls back to the runtime.
HOOKS_ONLY_LINK_FLAGS=""
if [[ " $ELISA_LINK_EXE_FLAGS " == *" -Wl,--unresolved-symbols=ignore-all "* ]]; then
  HOOKS_ONLY_LINK_FLAGS="-Wl,--unresolved-symbols=report-all"
fi

pass=0
diverged=0
skipped=0
expected_divergences=0
unexpected_agreements=0

# A case named *.xfail.elisa documents a divergence that is already known and
# not yet fixed. It keeps the gap visible without turning the suite red, and it
# fails loudly the day the gap closes so the case gets promoted.
is_expected_divergence() {
  [[ "$1" == *.xfail ]]
}

report_divergence() {
  if is_expected_divergence "$1"; then
    echo "XFAIL $1: $2 (known)"
  else
    echo "DIVERGE $1: $2"
  fi
}

# ---- one case (worker mode): prints exactly one classified line and exits.
# PARALLEL (Phase T, 2026-09-06): cases are independent, so they run under `xargs -P`
# (ELISA_DIFF_JOBS, default = core count) by re-entering this script as
# `--one <work> <source>`; the parent reduces the per-case lines in sorted order so the
# report is deterministic whatever the scheduling.
one_case() {
  local source="$1" name
  name="$(basename "$source" .elisa)"
  # A case stage0 itself rejects is not a stage1 finding; skip rather than
  # reporting a divergence against a baseline that never worked.
  if ! "$STAGE0" -emit obj -O0 -o "$WORK/$name.s0.o" "$source" >"$WORK/$name.s0.log" 2>&1; then
    echo "SKIP $name (stage0 rejected it)"; return 0
  fi
  if ! bash "$STAGE1" -O0 -o "$WORK/$name.s1.o" "$source" >"$WORK/$name.s1.log" 2>&1; then
    # Carry the first line of stage1's own output: a wrapper REFUSAL (stale or dirty
    # product) reads identically to a codegen decline without it, and one such refusal
    # once reported the whole corpus as 89 codegen divergences.
    report_divergence "$name" "stage0 compiled it, stage1 did not: $(head -n 1 "$WORK/$name.s1.log" | cut -c1-160)"; return 0
  fi
  # stage0 bundles the runtime into its object; stage1 links against the
  # separately built runtime object. A case that pulls in std collections still
  # wants the runtime object, so fall back to linking it in.
  clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS $HOOKS_ONLY_LINK_FLAGS -o "$WORK/$name.s0" "$WORK/$name.s0.o" "$HOOKS" >>"$WORK/$name.s0.log" 2>&1 ||
    clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/$name.s0" "$WORK/$name.s0.o" "$RUNTIME" >>"$WORK/$name.s0.log" 2>&1
  clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/$name.s1" "$WORK/$name.s1.o" "$RUNTIME" >>"$WORK/$name.s1.log" 2>&1
  if [[ ! -x "$WORK/$name.s0" || ! -x "$WORK/$name.s1" ]]; then
    echo "SKIP $name (link failed on one side)"; return 0
  fi
  "$WORK/$name.s0" >"$WORK/$name.s0.out" 2>&1
  local status0=$?
  "$WORK/$name.s1" >"$WORK/$name.s1.out" 2>&1
  local status1=$?
  if [[ "$status0" -ne "$status1" ]]; then
    report_divergence "$name" "stage0 exit=$status0, stage1 exit=$status1"; return 0
  fi
  if ! diff -q "$WORK/$name.s0.out" "$WORK/$name.s1.out" >/dev/null; then
    report_divergence "$name" "same exit status, different output"; return 0
  fi
  if [[ "$status0" -ne 0 ]]; then
    echo "SKIP $name (both generations agree on failure exit=$status0)"; return 0
  fi
  if is_expected_divergence "$name"; then
    echo "UNEXPECTED-PASS $name: agrees now; drop the .xfail suffix"; return 0
  fi
  echo "PASS $name"
}

if [[ "${1:-}" == "--one" ]]; then
  exec </dev/null
  one_case "$3" > "$(mktemp "$WORK/res/r.XXXXXX")"
  exit 0
fi

source "$ROOT/test/parity/shared/host_jobs.sh"
JOBS="${ELISA_DIFF_JOBS:-$(elisa_host_jobs)}"
mkdir -p "$WORK/res"
bash "$ROOT/scripts/write_profiler_hook_fallbacks.sh" > "$WORK/profiler_hooks.c"
clang -c -o "$HOOKS" "$WORK/profiler_hooks.c" || { echo "unable to build the profiler hook fallbacks" >&2; exit 2; }
# Cases sit in one topic folder each below cases/ (a case kept at the top of cases/ counts
# too). Files one level deeper are helpers a case includes, never cases themselves.
find "$CASES" -mindepth 1 -maxdepth 2 -name '*.elisa' -print0 \
  | xargs -0 -P "$JOBS" -n 1 env ELISACORE_BIN="$STAGE0" bash "$0" --one "$WORK"

cat "$WORK/res"/r.* 2>/dev/null | sort -k2 > "$WORK/results.txt"
grep -v '^PASS ' "$WORK/results.txt"
pass="$(grep -c '^PASS ' "$WORK/results.txt")"
diverged="$(grep -c '^DIVERGE ' "$WORK/results.txt")"
expected_divergences="$(grep -c '^XFAIL ' "$WORK/results.txt")"
skipped="$(grep -c '^SKIP ' "$WORK/results.txt")"
unexpected_agreements="$(grep -c '^UNEXPECTED-PASS ' "$WORK/results.txt")"

echo "differential: $pass agreed, $diverged diverged, $expected_divergences xfail, $skipped skipped, $unexpected_agreements unexpected-pass"
[[ "$diverged" -eq 0 && "$unexpected_agreements" -eq 0 ]]
