#!/usr/bin/env bash
# Do both compiler drivers accept and reject the same programs?
#
# The other semantic checks read what the analyzer reports. This one runs each driver to an
# object file over every diagnostics fixture and compares the exit status, so it also sees a
# finding the analyzer reports and the driver then fails to reject on.
#
# Two configurations, each seeing what the other cannot:
#   bare     the fixture as written. Stage0 has containers and tuples built in; Stage1 lowers
#            them to definitions in the standard library, which a fixture without an include
#            does not have.
#   withstd  the fixture behind the standard library, as every real program is compiled. A
#            function Stage1 declines in `bare` is analysed in full here.
#
# Every disagreement fails unless the fixture itself records it, in a line
#   # acceptance: stage1 refuses -- REASON      or      # acceptance: stage1 accepts -- REASON
# List one only where Stage0 is wrong. A record holds for its own direction, and once the
# compilers agree in both configurations it fails the check until it is removed.
#
# gate-shards: 8 — the gate runs this check as 8 checks (more on a wide pool), each comparing
# both configurations over its share of the fixtures (test/parity/shared/gate_runner/gate_shard.sh).
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
export ELISA_CORE REPO_ROOT

ACCEPT_TIMEOUT="${ELISA_ACCEPT_TIMEOUT:-300}"
[[ "$ACCEPT_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || { echo "ELISA_ACCEPT_TIMEOUT must be positive" >&2; exit 2; }

# The stage0 selector belongs only to the oracle invocation. Keep it out of the stage1
# wrapper's environment so this test cannot accidentally compile with the installed/default
# compiler or let an oracle-specific path affect the self-hosted product.
stage1_compile() {
    timeout "$ACCEPT_TIMEOUT" env -u ELISACORE_BIN -u ELISA_CORE -u REPO_ROOT \
        ELISA_STAGE1_BIN="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}" \
        ELISA_RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$REPO_ROOT/build/runtime/elisacore_runtime.o}" \
        bash "$REPO_ROOT/scripts/elisac_stage1.sh" "$@"
}

compiler_log_has_crash() {
    # Go runtime crashes use exit 2, just like some ordinary compiler declines.
    # Require both a crash heading and stack evidence, not the exit code alone.
    grep -Eq '^(fatal error: |panic: )' "$1" &&
        grep -Eq '^(runtime stack:|goroutine [0-9]+ )' "$1"
}

compiler_log_has_infrastructure_failure() {
    grep -Eq '^(stage[01] product is stale:|stage[01] provenance cannot be verified:|build incomplete: initial analysis checkpoint saved)' "$1"
}

# WORKER: `--one <mode> <resdir> <src>` compares both drivers on ONE fixture in a private
# temp dir and writes a single result line (`same|ACCEPT-GAP|REJECT-GAP <tab> name <tab> r1`).
# Every fixture is independent, so the fixtures run under xargs -P.
if [[ "${1:-}" == "--one" ]]; then
    mode="$2"; resdir="$3"; src="$4"
    exec </dev/null
    w="$(mktemp -d "$resdir/case.XXXXXX")"
    probe="$src"
    if [ "$mode" = withstd ]; then
        # The probe keeps one path per fixture from run to run (fixture names are unique):
        # Stage0's object cache keys on the source path, so an accepted probe is answered
        # from it again. The file is replaced only when its text changes.
        probe_dir="$REPO_ROOT/build/driver-acceptance/withstd"
        mkdir -p "$probe_dir"
        probe="$probe_dir/$(basename "$src")"
        # `std:` names each compiler's own copy of the std. A path into this repository
        # would give Stage0 a second copy beside the one a fixture's own `std:` include
        # reaches, and every type in it would be declared twice.
        { printf 'include "std:elisacore_runtime.elisa"\n\n'; cat "$src"; } > "$w/probe.elisa"
        cmp -s "$w/probe.elisa" "$probe" || mv "$w/probe.elisa" "$probe"
    fi
    timeout "$ACCEPT_TIMEOUT" env ELISACORE_CODEGEN_JOBS="$STAGE0_CODEGEN_JOBS" \
        "$ELISACORE_BIN" -emit obj -o "$w/s0.o" "$probe" >"$w/stage0.compile.log" 2>&1; r0=$?
    stage1_compile -emit obj -o "$w/s1.o" "$probe" >"$w/stage1.compile.log" 2>&1; r1=$?
    a0=$([ "$r0" -eq 0 ] && echo accept || echo reject)
    a1=$([ "$r1" -eq 0 ] && echo accept || echo reject)
    verdict=same
    if [[ "$r0" -ge 124 || "$r1" -ge 124 ]]; then
        verdict=INCONCLUSIVE
    elif { [[ "$r0" -ne 0 ]] && { compiler_log_has_crash "$w/stage0.compile.log" || compiler_log_has_infrastructure_failure "$w/stage0.compile.log"; }; } ||
         { [[ "$r1" -ne 0 ]] && { compiler_log_has_crash "$w/stage1.compile.log" || compiler_log_has_infrastructure_failure "$w/stage1.compile.log"; }; }; then
        verdict=INCONCLUSIVE
    elif [ "$a0" != "$a1" ]; then
        [ "$a0" = reject ] && verdict=ACCEPT-GAP || verdict=REJECT-GAP
        case "$verdict:$(sed -n 's/^# acceptance: \(stage1 [a-z]*\) -- ..*/\1/p' "$src")" in
            "ACCEPT-GAP:stage1 accepts" | "REJECT-GAP:stage1 refuses") verdict=RECORDED ;;
        esac
    fi
    deliberate=""
    grep -q '^# corpus: deliberate-decline' "$src" && deliberate="deliberate Stage1 rejection"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$verdict" "$(basename "$src")" "$r1" "$r0" "$w" "$deliberate" > "$resdir/$(basename "$src").res"
    exit 0
fi

source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
# Stage0 answers go through tools/s0cache (run_all.sh already routes them there). It caches
# -emit obj calls only for an explicit worker count, so pass Stage0's own default, the
# host's CPUs; most fixtures here are rejections, which it replays without an object.
if [[ "${ELISA_S0_CACHE:-1}" != 0 && -z "${ELISA_S0_REAL:-}" ]]; then
    export ELISA_S0_REAL="$ELISACORE_BIN"
    ELISACORE_BIN="$REPO_ROOT/tools/s0cache"
fi
export ELISACORE_BIN STAGE0_CODEGEN_JOBS="${ELISACORE_CODEGEN_JOBS:-$(getconf _NPROCESSORS_ONLN)}"
# Both compilers are checked fresh once before the first fixture and once after the last
# (test/parity/shared/compiler_freshness_bracket.sh); the wrapper compiles between skip
# their own check. The Stage1 check runs in the environment stage1_compile gives them.
source "$REPO_ROOT/test/parity/shared/compiler_freshness_bracket.sh"
compiler_freshness_bracket_open "${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}" "$ELISACORE_BIN" \
    -u ELISACORE_BIN -u ELISA_CORE -u REPO_ROOT \
    ELISA_STAGE1_BIN="${ELISA_STAGE1_BIN:-$REPO_ROOT/bin/elisac-stage1}" \
    ELISA_RUNTIME_OBJ="${ELISA_RUNTIME_OBJ:-$REPO_ROOT/build/runtime/elisacore_runtime.o}" || exit $?

WORK="$(mktemp -d)"
cleanup_acceptance() {
    local exit_status=$?
    if [[ "$exit_status" -eq 0 ]]; then
        rm -rf "$WORK"
    else
        echo "driver acceptance: failure evidence retained at $WORK" >&2
    fi
}
trap cleanup_acceptance EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
source "$REPO_ROOT/test/parity/shared/host_jobs.sh"
JOBS="${ELISA_ACCEPT_JOBS:-${ELISA_JOBS:-$(elisa_host_jobs)}}"

# The fixtures sit in topic folders below test/fixtures/diagnostics; their file names are
# unique, so each worker's result file is named after the fixture alone. This run compares
# its shard of them: all of them unless the gate split the check.
source "$REPO_ROOT/test/parity/shared/gate_runner/gate_shard.sh"
fixture_count="$(find "$REPO_ROOT/test/fixtures/diagnostics" -name '*.elisa' -print | wc -l | tr -d '[:space:]')"
find "$REPO_ROOT/test/fixtures/diagnostics" -name '*.elisa' -print0 | LC_ALL=C sort -z | gate_shard_paths > "$WORK/fixtures"
if [[ "$fixture_count" -gt 0 && ! -s "$WORK/fixtures" ]]; then
    gate_shard_nothing_to_do "driver acceptance" "$fixture_count"
fi

# Compare both drivers over every fixture. $1 is "bare" or "withstd"; echoes the
# disagreement count and prints one line per disagreement (sorted, so gate logs diff).
compare_all() {
    local mode="$1" disagree=0 accept_gap=0 reject_gap=0 inconclusive=0 processed=0 resdir="$WORK/$1" verdict name r1 r0 logs deliberate note expected actual
    mkdir -p "$resdir"
    expected="$(tr -cd '\0' < "$WORK/fixtures" | wc -c | tr -d '[:space:]')"
    if [ "$expected" -eq 0 ]; then
        echo "  [$mode] INCONCLUSIVE: no diagnostic fixtures found" >&2
        echo "0 0 0 1"
        return
    fi
    if ! xargs -0 -P "$JOBS" -n 1 bash "${BASH_SOURCE[0]}" --one "$mode" "$resdir" < "$WORK/fixtures"; then
        echo "  [$mode] INCONCLUSIVE: a fixture worker failed" >&2
        inconclusive=$((inconclusive + 1))
    fi
    actual="$(find "$resdir" -maxdepth 1 -name '*.res' -print | wc -l | tr -d '[:space:]')"
    if [ "$actual" -ne "$expected" ]; then
        echo "  [$mode] INCONCLUSIVE: $actual results for $expected fixtures" >&2
        inconclusive=$((inconclusive + 1))
    fi
    while IFS=$'\t' read -r verdict name r1 r0 logs deliberate; do
        processed=$((processed + 1))
        if [[ ! "$r0" =~ ^[0-9]+$ || ! "$r1" =~ ^[0-9]+$ || -z "$name" || -z "$logs" ]]; then
            echo "  [$mode] INCONCLUSIVE: malformed fixture result for $name" >&2
            inconclusive=$((inconclusive + 1))
            continue
        fi
        [ "$verdict" = same ] || [ "$verdict" = RECORDED ] && continue
        if [[ "$verdict" = INCONCLUSIVE ]]; then
            inconclusive=$((inconclusive + 1))
            echo "  [$mode] INCONCLUSIVE $name (stage0=$r0 stage1=$r1; logs=$logs)" >&2
            continue
        fi
        disagree=$((disagree + 1))
        if [ "$verdict" = ACCEPT-GAP ]; then
            accept_gap=$((accept_gap + 1))
            echo "  [$mode] ACCEPT-GAP $name (stage0 exits $r0, stage1 accepts; logs=$logs)" >&2
        else
            reject_gap=$((reject_gap + 1))
            note=""
            [ -z "$deliberate" ] || note="; $deliberate"
            echo "  [$mode] REJECT-GAP $name (stage0 accepts, stage1 exits $r1$note; logs=$logs)" >&2
        fi
    done < <(cat "$resdir"/*.res 2>/dev/null | sort -t $'\t' -k2)
    if [ "$processed" -ne "$expected" ]; then
        echo "  [$mode] INCONCLUSIVE: $processed readable results for $expected fixtures" >&2
        inconclusive=$((inconclusive + 1))
    fi
    echo "$disagree $accept_gap $reject_gap $inconclusive"
}

status=0
for mode in bare withstd; do
    read -r disagree accept_gap reject_gap inconclusive <<< "$(compare_all "$mode")"
    if [[ "$inconclusive" -gt 0 ]]; then
        echo "driver acceptance [$mode] INCONCLUSIVE: $inconclusive timeout/signal/infrastructure exits" >&2
        status=1
    fi
    if [ "$disagree" -gt 0 ]; then
        echo "driver acceptance [$mode] FAILED: $disagree disagreements ($accept_gap accept-gap, $reject_gap reject-gap)" >&2
        status=1
    elif [[ "$inconclusive" -eq 0 ]]; then
        echo "driver acceptance [$mode] OK: no disagreements"
    fi
done
# A record that neither configuration needed describes a difference that is gone.
recorded=0
while IFS= read -r -d '' fixture; do
    grep -q '^# acceptance:' "$fixture" || continue
    recorded=$((recorded + 1))
    if ! grep -q '^RECORDED' "$WORK"/{bare,withstd}/"$(basename "$fixture").res"; then
        echo "driver acceptance FAILED: ${fixture#"$REPO_ROOT"/} records a difference that is gone or of the other kind" >&2
        status=1
    fi
done < "$WORK/fixtures"
[ "$recorded" -eq 0 ] || echo "driver acceptance: $recorded recorded differences"
if ! compiler_freshness_bracket_close; then
    echo "driver acceptance INCONCLUSIVE: a compiler was stale or replaced by the end of the run" >&2
    status=1
fi
exit $status
