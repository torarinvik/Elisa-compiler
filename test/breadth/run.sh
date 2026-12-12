#!/usr/bin/env bash
# Breadth triage: build the parse reporter and sweep one or more corpus roots,
# printing per-file parse-error counts (0-error files are silent). Use it to
# find real stage1 parse/semantic gaps against large external corpora.
#
#   test/breadth/run.sh [--write-baseline FILE|--baseline FILE] <dir> [<dir> ...]
#   test/breadth/run.sh --write-folder-baselines|--folder-baselines <dir> [<dir> ...]
#
# A baseline is a table of each file's diagnostic count. `--baseline FILE` checks every
# scanned file against one table. `--folder-baselines` gives each <dir> its own table,
# <dir>/diagnostic_counts.baseline.tsv, naming only the files below that <dir>: this is
# how test/fixtures/diagnostics keeps one short table per area folder. The `--write-`
# forms record the counts of this run instead of checking them.
#
# Each file is piped to build/parse_report, which prints `P <n>` (parse errors)
# then `D <n>` (semantic diagnostics). Note: semantic diagnostics are computed
# per-file in ISOLATION, so cross-file name references show as UndefinedName —
# only the P (parse) count is meaningful for a single file. Files under a
# `_unused/` path segment (or named `*_unused.elisa`) are skipped (stale,
# intentionally not maintained) — see the precise glob below.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
# PARALLEL (Phase T, 2026-09-06): one `parse_report` per file, files independent, so the scan
# fans out under `xargs -P` (ELISA_BREADTH_JOBS, default = core count) via `--one <out> <file>...`;
# each worker writes one observation line per file to its own file and the parent merges them in
# path order (the baseline is sorted anyway).
one_file() {
    local f="$1" report p diag relative_f
    report=$(stage1_report "$f")
    # Read the two `P <n>` / `D <n>` lines WITHOUT a pipe. `printf … | head -1` raced head's
    # exit: head closes the pipe after one line, printf takes SIGPIPE, and under `pipefail`
    # + `set -e` the worker died with no observation line — which the parallel sweep then
    # scored as a baseline mismatch. Rare when this loop was serial, frequent under xargs -P.
    if ! read -r p diag < <(awk '
        NR == 1 && /^P [0-9]+$/ { parse_count = $2 }
        /^D [0-9]+$/ { diagnostic_count = $2 }
        END {
            if (parse_count != "" && diagnostic_count != "")
                print parse_count, diagnostic_count
        }
    ' <<< "$report"); then
        printf 'invalid reporter output for %s\n%s\n' "$f" "$report" >&2
        return 1
    fi
    relative_f="${f#"$ROOT"/}"
    printf '%s\t%s\t%s\n' "$relative_f" "$diag" "$p"
}
# A file that includes another is checked by the driver; see stage1_report.sh.
source "$ROOT/test/parity/shared/stage1_report.sh"
if [ "${1:-}" = "--one" ]; then
    exec </dev/null
    # mktemp names the worker's file: a name spelled from the scanned path can pass the
    # 255-byte file-name limit once the files sit a few folders deep.
    observation="$(mktemp "$2/observation.XXXXXX")"
    shift 2
    # A worker reports a batch of files: starting one shell per file cost more than the
    # reports themselves.
    for file in "$@"; do
        one_file "$file"
    done > "$observation"
    exit 0
fi
STAGE1_BIN="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}"
RPT="${ELISA_PARSE_REPORT:-$ROOT/build/parse_report}"

# The breadth sweep is a stage1 product gate. Keep its reporter construction in the
# shared helper so a standalone invocation and run_all use the same stage1 binary,
# runtime object, freshness guard, and atomic publication path.
export REPO_ROOT="$ROOT" ELISA_STAGE1_BIN="$STAGE1_BIN" ELISA_RUNTIME_OBJ="$RUNTIME_OBJ" ELISA_PARSE_REPORT="$RPT"
source "$ROOT/test/parity/shared/build_parse_report.sh"

total=0
files=0
witherr=0
mode=report
baseline_file=
FOLDER_BASELINE=diagnostic_counts.baseline.tsv
case "${1:-}" in
    --write-baseline|--baseline)
        mode="${1#--}"
        baseline_file="${2:?missing baseline file}"
        shift 2 ;;
    --write-folder-baselines|--folder-baselines)
        mode="${1#--}"
        shift ;;
esac
[ "$#" -gt 0 ] || {
    echo "usage: $0 [--write-baseline FILE|--baseline FILE] <dir> [<dir> ...]" >&2
    echo "       $0 --write-folder-baselines|--folder-baselines <dir> [<dir> ...]" >&2
    exit 2
}

observed_file="$(mktemp)"
folder_observed_file="$observed_file.folder"
trap 'rm -f "$observed_file" "$folder_observed_file"' EXIT INT TERM HUP
if [ "$mode" = baseline ]; then
    [ -f "$baseline_file" ] || { echo "baseline not found: $baseline_file" >&2; exit 2; }
fi
if [ "$mode" = folder-baselines ]; then
    for d in "$@"; do
        [ -f "${d%/}/$FOLDER_BASELINE" ] || { echo "baseline not found: ${d%/}/$FOLDER_BASELINE" >&2; exit 2; }
    done
fi

obs_dir="$(mktemp -d)"
source "$REPO_ROOT/test/parity/shared/host_jobs.sh"
JOBS="${ELISA_BREADTH_JOBS:-$(elisa_host_jobs)}"
# Files per worker process.
BREADTH_BATCH=8
# Skip corpus files parked as stale/unmaintained: a path SEGMENT named `_unused`
# (…/_unused/…) or a basename ending `_unused.elisa`. Deliberately NOT the bare
# substring `_unused` — that would also swallow legitimate source like
# check_unused_expression.elisa if this sweep is ever pointed at src/. Every folder's
# files go through one fan-out, so small folders do not leave workers idle.
for d in "$@"; do
    find "${d%/}" -name '*.elisa' 2>/dev/null
done | grep -v '/_unused/' | grep -v '_unused\.elisa$' | tr '\n' '\0' \
  | xargs -0 -P "$JOBS" -n "$BREADTH_BATCH" env RPT="$RPT" ROOT="$ROOT" STAGE1_BIN="$STAGE1_BIN" bash "$0" --one "$obs_dir"
cat "$obs_dir"/observation.* 2>/dev/null | sort > "$obs_dir/all.tsv"
rm -f "$obs_dir"/observation.*
while IFS=$'\t' read -r relative_f diag p; do
    files=$((files + 1))
    printf '%s\t%s\n' "$relative_f" "$diag" >> "$observed_file"
    if [ "${p:-0}" -gt 0 ] 2>/dev/null; then
        witherr=$((witherr + 1))
        total=$((total + p))
        printf '%4d  %s\n' "$p" "$relative_f"
    fi
done < "$obs_dir/all.tsv"
rm -rf "$obs_dir"

# write_baseline TABLE OBSERVED: record the observed counts as TABLE.
write_baseline() {
    {
        printf '# path relative to the repository root\tdiagnostic count\n'
        while IFS=$'\t' read -r f d; do
            printf '%s\t%s\n' "${f#"$ROOT"/}" "$d"
        done < "$2" | sort
    } > "$1"
    echo "wrote breadth diagnostic baseline: $1 ($(wc -l < "$2" | tr -d ' ') files)"
}

# check_baseline TABLE OBSERVED: every observed count must equal TABLE's, and every file
# TABLE names must have been observed.
check_baseline() {
    awk -F '\t' '
        FILENAME == ARGV[1] {
            if ($1 != "" && $1 !~ /^#/) expected[$1] = $2
            next
        }
        {
            wanted = $1 in expected ? expected[$1] : "MISSING"
            if (wanted != $2) {
                printf "diagnostic-count changed: %s (%s -> %s)\n", $1, wanted, $2
                changed++
            }
            seen[$1] = 1
            checked++
        }
        END {
            for (path in expected)
                if (!(path in seen)) {
                    printf "baseline file missing from scan: %s (expected %s diagnostics)\n", path, expected[path]
                    changed++
                }
            if (changed) {
                printf "breadth baseline FAILED: %d file(s) changed in %s\n", changed, ARGV[1] > "/dev/stderr"
                exit 1
            }
            printf "breadth baseline OK: %d files unchanged (%s)\n", checked, ARGV[1]
        }
    ' "$1" "$2"
}

# observed_below DIR: the observed rows for the files below DIR, whose table names only them.
observed_below() {
    local prefix="${1%/}"
    prefix="${prefix#"$ROOT"/}/"
    awk -F '\t' -v prefix="$prefix" 'index($1, prefix) == 1' "$observed_file"
}

status=0
case "$mode" in
    write-baseline) write_baseline "$baseline_file" "$observed_file" ;;
    baseline) check_baseline "$baseline_file" "$observed_file" || status=1 ;;
    write-folder-baselines|folder-baselines)
        for d in "$@"; do
            observed_below "$d" > "$folder_observed_file"
            if [ "$mode" = write-folder-baselines ]; then
                write_baseline "${d%/}/$FOLDER_BASELINE" "$folder_observed_file"
            else
                check_baseline "${d%/}/$FOLDER_BASELINE" "$folder_observed_file" || status=1
            fi
        done ;;
esac
echo "---"
echo "scanned=$files  files-with-parse-errors=$witherr  total-parse-errors=$total"
exit "$status"
