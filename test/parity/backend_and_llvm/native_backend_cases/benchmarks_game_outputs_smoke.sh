#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The Benchmarks Game programs (test/bench/benchmarksgame) compute the outputs the benchmark
# requires.
#
# Stage1 builds each program at -O3, runs it at the benchmark's small size and compares its
# output byte for byte with the reference output in reference/expected. The programs that read
# a FASTA file on standard input get the output of the fasta program at that size.
# A program whose output drifts is either miscompiled or has stopped following the benchmark,
# and either way its timings no longer mean anything.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WRAPPER="$ROOT/scripts/elisac_stage1.sh"
PROGRAMS="$ROOT/test/bench/benchmarksgame"
EXPECTED="$PROGRAMS/reference/expected"
fail() { printf 'benchmarks game outputs smoke FAILED: %s\n' "$1" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-benchmarks-game.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
ulimit -c 0 || true

# PROGRAM  REFERENCE-NAME  ARGUMENT, where the argument "stdin" means the fasta output.
CASES=(
    "binary-trees binarytrees 10"
    "fannkuch-redux fannkuchredux 7"
    "fasta fasta 1000"
    "k-nucleotide knucleotide stdin"
    "mandelbrot mandelbrot 200"
    "n-body nbody 1000"
    "pidigits pidigits 30"
    "regex-redux regexredux stdin"
    "reverse-complement revcomp stdin"
    "spectralnorm spectralnorm 100"
)

for case_line in "${CASES[@]}"; do
    read -r program _ _ <<<"$case_line"
    bash "$WRAPPER" -emit exe -O3 -o "$WORK/$program" "$PROGRAMS/$program.elisa" >"$WORK/$program.log" 2>&1 \
        || fail "stage1 could not build $program: $(grep -v warning "$WORK/$program.log" | head -5)"
done

"$WORK/fasta" 1000 >"$WORK/fasta.input"
for case_line in "${CASES[@]}"; do
    read -r program reference argument <<<"$case_line"
    if [[ "$argument" == stdin ]]; then
        "$WORK/$program" <"$WORK/fasta.input" >"$WORK/$program.out" || fail "$program exited $?"
    else
        "$WORK/$program" "$argument" >"$WORK/$program.out" || fail "$program exited $?"
    fi
    cmp -s "$WORK/$program.out" "$EXPECTED/$reference-output.txt" \
        || fail "$program printed output that differs from $EXPECTED/$reference-output.txt"
done
echo "benchmarks game outputs smoke OK (${#CASES[@]} programs match their reference outputs)"
