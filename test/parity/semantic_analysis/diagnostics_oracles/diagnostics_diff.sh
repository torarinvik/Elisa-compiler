#!/usr/bin/env bash
# Differential diagnostic oracle: compare stage0's semantic diagnostics with stage1's
# machine-readable reporter over standalone fixtures. Stage1 may add sound supplemental
# diagnostics (for example unused-name warnings), so the oracle requires every stage0
# message to be represented by a stage1 message, but does not require equal counts.
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
FIXTURES="${DIAGNOSTIC_DIFF_FIXTURES:-$REPO_ROOT/test/fixtures/diagnostics}"

# A worker (`--one`, below) is given the oracle, the reporter and the product by the parent,
# which has resolved and checked them; checking them again took most of each fixture's time.
if [ "${1:-}" != "--one" ]; then
    source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
    source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
fi
source "$REPO_ROOT/test/parity/shared/stage1_report.sh"

# Strips the LOCATION prefix and collapses runs of whitespace. Nothing else.
#
# It used to also run `s/[^[:alnum:]_]+/ /g`, flattening every quote, colon, paren and
# backtick to a space — so the comparison was blind to punctuation, and 66 of stage0's 190
# messages differed from stage1's in ways this gate reported as identical: `'x'` where
# stage0 writes `"x"`, `add can[Abort.Panic]` for `add can Abort.Panic`, `cannot be used;`
# for `cannot be used:`, a missing `&` on `static u8&`, and one hint whose parenthetical
# was the exact inverse of stage0's. All fixed; the strictness is what keeps them fixed.
normalize() {
    sed -E \
        -e 's/^[^:]*:[0-9]+:[0-9]+(-[0-9]+(:[0-9]+)?)?:[[:space:]]*//' \
        -e 's/^  L[0-9]+[[:space:]]*//' \
        -e 's/[[:space:]]+/ /g' \
        -e 's/^ //' -e 's/ $//'
}

# Stage0 messages that Stage1 does not print, each as `FIXTURE: MESSAGE`. An entry holds for its
# own fixture alone and is ASSERTED, not skipped: once Stage0 stops printing the message there, or
# Stage1 starts to, the entry fails the check until it is removed. List a message only where
# Stage0 is wrong; where Stage1 is, fix Stage1.
KNOWN_DIVERGENCES=(
    # `return w` copies the i64 that `w` refers to, so nothing borrowed leaves the function. Stage0
    # accepts the same line in the first fixture's next function, where `w` is assigned again.
    'storage_dependency_write_through.pos.elisa: value tied to region parameter "__rg_xs" cannot be returned with a region-less type (its lifetime is the caller'"'"'s "__rg_xs" region); annotate the return type with `@__rg_xs` (e.g. `-> view[u8] @__rg_xs`) so the borrow stays tied to the caller'"'"'s region'
    'storage_dependency_whole_assignment.pos.elisa: value tied to region parameter "__rg_xs" cannot be returned with a region-less type (its lifetime is the caller'"'"'s "__rg_xs" region); annotate the return type with `@__rg_xs` (e.g. `-> view[u8] @__rg_xs`) so the borrow stays tied to the caller'"'"'s region'
    # The program writes no suffix: Stage0 means the literal it puts in itself for `count`.
    'range_comprehension_shapes.neg.elisa: warning: numeric literal suffix "usize" is discouraged; let the literal type be inferred from context or use an explicit cast'
)
known_hit=()

# stage1_report checks a fixture that includes a file with the driver (see stage1_report.sh).
stage1_messages() {
    stage1_report "$1" \
        | awk '/^D [0-9]+$/{in_diag=1; next} in_diag && /^  L[0-9]+ /{sub(/^  L[0-9]+ /, ""); print}' \
        | normalize
}

stage0_messages() {
    local err status
    err="$(mktemp)"
    "$ELISACORE_BIN" -emit semantic "$1" >/dev/null 2>"$err"
    status=$?
    if [ "$status" -ne 0 ] || [ -s "$err" ]; then
        # -a: the lowered program stage0 prints here spells a nursery's generated names with
        # a NUL byte, which would make grep call the report a binary file.
        grep -aE ':[0-9]+:[0-9]+' "$err" | normalize
    fi
    rm -f "$err"
    return 0
}

# PARALLEL: each fixture is two independent compiler runs, so they fan out under `xargs -P`
# (ELISA_DIAG_JOBS, else the gate's fair share ELISA_JOBS, else the core count) by
# re-entering this script as `--one <work> <fixture>`. A worker writes its mismatch blocks
# plus one trailing `#failed N` / `#known <msg>` line per fixture; the parent reduces in
# fixture order.
#
# gate-shards: 8 — the gate runs this check as 8 checks (more on a wide pool), each over its
# share of the fixtures (test/parity/shared/gate_runner/gate_shard.sh). Every stage0 message
# must be matched in every shard, so the verdict is exact per shard.
one_fixture() {
    local fixture="$1" s0 s1 expected actual found is_known known failed=0
    s0="$(stage0_messages "$fixture")"
    s1="$(stage1_messages "$fixture")"
    while IFS= read -r expected; do
        [ -n "$expected" ] || continue
        found=0
        while IFS= read -r actual; do
            [ "$actual" = "$expected" ] && found=1
        done <<EOF
$s1
EOF
        if [ "$found" -eq 0 ]; then
            is_known=0
            for known in ${KNOWN_DIVERGENCES+"${KNOWN_DIVERGENCES[@]}"}; do
                [ "$known" = "$(basename "$fixture"): $expected" ] && is_known=1
            done
            if [ "$is_known" -eq 1 ]; then
                printf '#known %s\n' "$(basename "$fixture"): $expected"
            else
                printf 'diagnostic mismatch: %s\nstage0: %s\nstage1: %s\n' \
                    "${fixture#"$REPO_ROOT"/}" "$expected" "${s1//$'\n'/ | }"
                failed=$((failed + 1))
            fi
        fi
    done <<EOF
$s0
EOF
    printf '#failed %s\n' "$failed"
}

if [ "${1:-}" = "--one" ]; then
    exec </dev/null
    WORK="$2"
    one_fixture "$3" > "$WORK/$(basename "$3").out"
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
source "$REPO_ROOT/test/parity/shared/host_jobs.sh"
JOBS="${ELISA_DIAG_JOBS:-${ELISA_JOBS:-$(elisa_host_jobs)}}"
# The fixtures sit in topic folders below $FIXTURES; their file names are unique, so each
# worker's result file is named after the fixture alone. This run checks its shard of them.
source "$REPO_ROOT/test/parity/shared/gate_runner/gate_shard.sh"
find "$FIXTURES" -name '*.elisa' | LC_ALL=C sort | gate_shard_lines > "$WORK/fixtures"
fixture_count="$(find "$FIXTURES" -name '*.elisa' | wc -l | tr -d '[:space:]')"
if [ "$fixture_count" -gt 0 ] && [ ! -s "$WORK/fixtures" ]; then
    gate_shard_nothing_to_do "diagnostics diff" "$fixture_count"
fi
tr '\n' '\0' < "$WORK/fixtures" \
  | xargs -0 -P "$JOBS" -n 1 env ELISACORE_BIN="$ELISACORE_BIN" ELISA_CORE="$ELISA_CORE" RPT="$RPT" STAGE1_BIN="$STAGE1_BIN" \
      bash "$0" --one "$WORK"

failed=0
checked=0
while IFS= read -r fixture <&3; do
    checked=$((checked + 1))
    out="$WORK/$(basename "$fixture").out"
    [ -f "$out" ] || { echo "diagnostics diff FAILED: no result for $fixture (worker died)" >&2; failed=$((failed + 1)); continue; }
    grep -v '^#' "$out" >&2
    n="$(awk '/^#failed /{print $2}' "$out")"
    failed=$((failed + ${n:-0}))
    while IFS= read -r kn; do known_hit+=("${kn#\#known }"); done <<EOF
$(grep '^#known ' "$out")
EOF
done 3< "$WORK/fixtures"

if [ "$failed" -ne 0 ]; then
    echo "diagnostics diff FAILED: $failed stage0 diagnostic(s) missing or changed" >&2
    exit 1
fi

# A KNOWN divergence that stopped diverging must be removed from the list, or the list stops
# describing reality and the next reader trusts it. The run that checks its fixture tells, and an
# entry whose fixture is gone fails every run.
asserted=0
for known in ${KNOWN_DIVERGENCES+"${KNOWN_DIVERGENCES[@]}"}; do
    known_fixture="$(find "$FIXTURES" -name "${known%%: *}")"
    if [ -z "$known_fixture" ]; then
        # Another corpus (DIAGNOSTIC_DIFF_FIXTURES) need not hold the fixture.
        [ -n "${DIAGNOSTIC_DIFF_FIXTURES:-}" ] && continue
        echo "diagnostics diff FAILED: KNOWN_DIVERGENCES names a missing fixture: ${known%%: *}" >&2
        exit 1
    fi
    grep -qxF "$known_fixture" "$WORK/fixtures" || continue
    asserted=$((asserted + 1))
    still=0
    for hit in ${known_hit+"${known_hit[@]}"}; do
        [ "$hit" = "$known" ] && still=1
    done
    if [ "$still" -eq 0 ]; then
        echo "diagnostics diff FAILED: KNOWN_DIVERGENCES lists a message on which both compilers now agree;" >&2
        echo "  remove it from the list: $known" >&2
        exit 1
    fi
done

echo "diagnostics diff OK: $checked fixtures, byte-exact except $asserted asserted divergences"
