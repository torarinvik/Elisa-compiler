#!/usr/bin/env bash
# Replay stage0's FULL internal semantic test suite (src/semantic, ~2.4k tests)
# through stage1 and require accept/reject agreement, with a ratcheting baseline.
#
# The oracle snapshot is committed at test/fixtures/semantic_internal_oracle.tsv.gz.
# Regenerate it (stage0 checkout required, ~8 min) with:
#   cd "$ELISA_CORE/compiler" && \
#     ELISA_SEMANTIC_INTERNAL_PARITY_OUT=/tmp/internal_oracle.tsv go test ./src/semantic -count=1 && \
#     gzip -c /tmp/internal_oracle.tsv > <repo>/test/fixtures/semantic_internal_oracle.tsv.gz
#
# Row format (b64 = base64):
#   b64(filename) \t errors \t warnings \t b64(options-fingerprint) \t b64(source) \t b64(messages)
#
# Tier 1 (gated): clean-vs-diagnostic class must agree, EXCEPT rows whose options
# fingerprint enables stage0-only channels stage1 does not model yet (SMT, perf
# lints, overlay layouts, ...): those are counted separately and ratcheted, not
# required. The baseline file holds the allowed mismatch count; going ABOVE it
# fails, going below prints the new number to commit.
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SNAPSHOT="$REPO_ROOT/test/fixtures/semantic_internal_oracle.tsv.gz"
BASELINE_FILE="$REPO_ROOT/test/fixtures/semantic_internal.baseline"
if [[ "${1:-}" == "--chunk" ]]; then
    WORK="$2"
else
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fi

[[ -f "$SNAPSHOT" ]] || { echo "semantic internal diff FAILED: missing $SNAPSHOT" >&2; exit 1; }
[[ -f "$BASELINE_FILE" ]] || { echo "semantic internal diff FAILED: missing $BASELINE_FILE" >&2; exit 1; }
baseline="$(tr -d '[:space:]' < "$BASELINE_FILE")"

ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
export ELISA_CORE REPO_ROOT
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

ORACLE="$WORK/oracle.tsv"
# Workers (`--chunk`) share the parent's oracle; only the parent extracts and dedupes it.
if [[ "${1:-}" != "--chunk" ]]; then
gunzip -c "$SNAPSHOT" > "$ORACLE"

# Dedupe by (fingerprint, source); keep the MAX diagnostic count per key. stage0
# analyzes some sources twice under one options struct (a speculative pre-pass
# records an empty result before the real pass appends diagnostics), so a plain
# `sort -u` keeps an arbitrary row and can crown the empty pre-pass — making a
# correctly-diagnosing stage1 look like a false positive.
sort -t$'\t' -k4,4 -k5,5 "$ORACLE" | awk -F'\t' '
    function flush() { if (key != "") print best }
    {
        k = $4 "\t" $5
        if (k != key) { flush(); key = k; best = $0; bestn = $2 + $3; next }
        if ($2 + $3 > bestn) { best = $0; bestn = $2 + $3 }
    }
    END { flush() }
' | awk -F'\t' 'BEGIN { OFS = "\t" } { for (i = 1; i <= 7; i++) if ($i == "") $i = "."; NF = 7; print }' > "$WORK/deduped.tsv"
fi

total=0
mismatches=0
: > "$WORK/mismatches.tsv"

# Trusted-stdlib basenames (mirrors semantic/permissions_validation.go's runtimeStdBaseNames):
# a source with one of these names, or under an elisacore_std/ directory, is exempt from
# user-only passes (raw-atomic-surface removal). Replayed via a `# std` header.
is_runtime_std() {
    local path="$1"
    case "$(dirname -- "$path")" in
        */elisacore_std|elisacore_std) return 0 ;;
    esac
    case "$(basename -- "$path")" in
        allocator.elisa|arena.elisa|arena_alloc_realloc.elisa|arena_collection_stacks.elisa|\
        arena_defaults_and_pointers.elisa|arena_format.elisa|arena_lifecycle.elisa|\
        arena_region_blocks.elisa|arena_region_cache.elisa|collections.elisa|\
        collections_array_algorithms.elisa|collections_dict.elisa|collections_hashing.elisa|\
        collections_index_map.elisa|collections_inline_vec_flags.elisa|collections_set.elisa|\
        elisacore_json.elisa|elisacore_json_handles.elisa|elisacore_json_lex.elisa|\
        elisacore_json_parse.elisa|elisacore_json_values.elisa|elisacore_parse_float.elisa|\
        elisacore_parse_float_algorithms.elisa|elisacore_regex.elisa|elisacore_regex_automaton.elisa|\
        elisacore_regex_search.elisa|elisacore_runtime_string_views.elisa|debug_referee.elisa|deque.elisa|\
        elisacore_concurrency_threads.elisa|elisacore_concurrency_pool.elisa|\
        elisacore_concurrency_tasks.elisa|elisacore_concurrency_await.elisa|\
        elisacore_runtime.elisa|elisacore_runtime_concurrency.elisa|elisacore_runtime_prelude.elisa|\
        elisacore_runtime_strings.elisa|elisacore_runtime_system_bridge.elisa|heap.elisa|names.elisa|\
        native_runtime_support.elisa|runtime.elisa|stores.elisa|stores_core.elisa|\
        stores_packed_dense.elisa|stores_packed_encoding.elisa|stores_packed_sparse.elisa|\
        stores_rows.elisa|stores_types.elisa|test.elisa) return 0 ;;
    esac
    return 1
}
# stage0's shouldRejectRuntimeCarrierTypeUse, over the filename the oracle recorded: a path
# counts as real when it contains a `/` or resolves on disk, and an internal root disqualifies
# it again.
#
# "Resolves on disk" is decided in stage0's TEST process at RECORD time, not here. The suite
# runs with its working directory at compiler/src/semantic/, which holds no .elisa files, so a
# bare name resolves only when its own test wrote the file there first. Exactly one test does:
# TestUserSourceRejectsDirectArenaSurfaceType (runtime_carrier_warnings_test.go) writes
# arena_surface_user_fixture.elisa, analyses it, then deletes it. It is the only os.WriteFile in
# that package's tests; re-derive the list with
#   grep -rn 'os.WriteFile(' "$ELISA_CORE/compiler/src/semantic" --include='*_test.go'
# Probing `-e` here instead tested the GATE's working directory: it suppressed that row's
# warning (stage0 reported it), and it would flip any row whose name happened to exist wherever
# the gate was launched from.
carrier_path_is_real() {
    local path="$1"
    [[ -n "$path" && "$path" != "<unknown>" ]] || return 1
    case "$path" in
        */*) : ;;
        arena_surface_user_fixture.elisa) : ;;
        *) return 1 ;;
    esac
    case "$(basename -- "$path")" in
        generated_runner.elisa|execute_pool_tests_fixture.elisa) return 1 ;;
    esac
    case "/$path" in
        */compiler/runtime/elisacore_std/*|*/elisacore_std/*|*/elisac.elisalib/vendor/elisacore_std/*|\
        */vendor/elisacore_std/*|*/Code/frontend_elisacore/*|*/Code/elisacore_lua/*|\
        */Code/test_programs/*|*/Code/benchmarks/*|*/Code/lua/*|*/Code/zimdjson/*) return 1 ;;
    esac
    return 0
}

# PARALLEL (Phase T, 2026-09-06): the replay is one `parse_report` process per row and rows
# are independent, so the deduped oracle is split into ELISA_INTERNAL_JOBS chunks (default =
# core count) and each chunk is replayed by a re-entry of this script (`--chunk <work>
# <file>`), which writes `<file>.count` (total<TAB>mismatches) and `<file>.mismatches.tsv`.
# The parent sums the counts and concatenates the mismatch rows in chunk order, so the
# report is deterministic. Measured serial: ~2.5 min for 3210 rows.
replay_chunk() {
    local total=0 mismatches=0
    : > "$1.mismatches.tsv"
while IFS=$'\t' read -r fname_b64 errors warnings opts_b64 src_b64 msgs_b64 overlay_b64; do
    # `.` is the placeholder the dedupe writes for an empty column (see above); it is not
    # valid base64, so this can never shadow a real value.
    for v in fname_b64 opts_b64 src_b64 msgs_b64 overlay_b64; do
        [[ "${!v}" == "." ]] && printf -v "$v" '%s' ""
    done
    total=$((total + 1))
    opts="$(printf '%s' "$opts_b64" | openssl base64 -d -A)"
    hdr=""
    case "$opts" in
        *FlowLintMode:2*) hdr+=$'# flow-strict\n' ;;
        *FlowLintMode:1*) hdr+=$'# flow\n' ;;
    esac
    # EnforceGlobalPermissions (`-Wglobals`; `-Wstrict` implies it) is its own fingerprint
    # field, so it replays as its own header rather than riding on `# strict`. Emitted EARLY:
    # the reporter only scans the first five lines for headers, and a row that enables many
    # axes at once would otherwise push this one out of the window.
    case "$opts" in
        *EnforceGlobalPermissions:true*) hdr+=$'# globals\n' ;;
    esac
    case "$opts" in
        *EnforceUnsafePermissions:true*|*EnforceStrictProofs:true*) hdr+=$'# strict\n' ;;
    esac
    # Pure EnforceUnsafePermissions is a NARROWER axis than the `# strict` union above:
    # stage0 gates the raw-extern-call obligation on it ALONE, so a proof-only case must
    # not inherit that obligation. Emitted as an extra header.
    case "$opts" in
        *EnforceUnsafePermissions:true*) hdr+=$'# unsafe\n' ;;
    esac
    case "$opts" in
        *EnableSMT:true*) hdr+=$'# smt\n' ;;
    esac
    case "$opts" in
        *EmitProofHoleHints:true*) hdr+=$'# proofhole\n' ;;
    esac
    case "$opts" in
        *WarnDiscardedValues:true*) hdr+=$'# warn-discard\n' ;;
    esac
    case "$opts" in
        *EnforceProgressSafety:true*) hdr+=$'# progress\n' ;;
    esac
    case "$opts" in
        *RequireExternContracts:true*) hdr+=$'# strict-externs\n' ;;
    esac
    # regionStackCap is recorded in the fingerprint (an analyzer global some region-lifetime
    # tests override from the production default 64). Replay a NON-DEFAULT cap as a
    # `# regioncap N` header so stage1's region checker uses the same budget; the default 64
    # is stage1's own default and needs no header.
    case "$opts" in
        *regionStackCap=64*) : ;;
        *regionStackCap=*)
            rc="${opts##*regionStackCap=}"; rc="${rc%%[!0-9]*}"
            [ -n "$rc" ] && hdr+="# regioncap ${rc}"$'\n' ;;
    esac
    fname="$(printf '%s' "$fname_b64" | openssl base64 -d -A 2>/dev/null)"
    is_runtime_std "$fname" && hdr+=$'# std\n'
    # stage0 gates its WHOLE internal-runtime-carrier surface on the analyzed source's path
    # (semantic/runtime_carrier_warnings.go, shouldRejectRuntimeCarrierTypeUse): silent unless
    # the path is a real source path AND not under an internal root. The internal suite names
    # its cases with bare fixture filenames that do not resolve on disk, so the surface is off
    # for every row it recorded -- measured over this snapshot: 3247 of 3248 distinct names
    # have no `/` and do not exist, and the one that resolves is under `elisacore_std/`, which
    # is an internal root. Replay that condition rather than letting stage1 report a carrier
    # warning the oracle never made.
    carrier_path_is_real "$fname" || hdr+=$'# nopath\n'
    # Option-injected overlay layouts (7th column) are replayed as their IN-SOURCE
    # spelling: `struct L layout(guest[, size: N]):` with `field: u<W*8> at OFF` lines.
    overlay_src=""
    if [[ -n "${overlay_b64:-}" ]]; then
        overlay_src="$(printf '%s' "$overlay_b64" | openssl base64 -d -A 2>/dev/null | awk -F'|' 'NF>=4 {
            hdr = "struct " $1 " layout(guest"
            if ($2+0 > 0) hdr = hdr ", size: " $2
            if ($3+0 > 0) hdr = hdr ", stride: " $3
            print hdr "):"
            n = split($4, fs, ",")
            for (i = 1; i <= n; i++) {
                split(fs[i], parts, ":")
                w = parts[3] + 0; bits = (w > 0 ? w * 8 : 64)
                line = "\t" parts[1] ": u" bits " at " parts[2]
                if (parts[4] + 0 > 0) line = line " requires size >= " parts[4]
                print line
            }
            print ""
        }')"
    fi
    out="$({ printf '%s' "$hdr"; if [[ -n "$overlay_src" ]]; then printf '%s\n' "$overlay_src"; fi; printf '%s' "$src_b64" | openssl base64 -d -A; } | "$RPT")"
    parse_errors="$(printf '%s\n' "$out" | awk '$1 == "P" && v == "" { v = $2 } END { print v }')"
    diagnostics="$(printf '%s\n' "$out" | awk '$1 == "D" && v == "" { v = $2 } END { print v }')"
    [[ -n "$parse_errors" ]] || parse_errors=999999
    [[ -n "$diagnostics" ]] || diagnostics=999999
    expected_class=0
    actual_class=0
    [[ $((errors + warnings)) -gt 0 ]] && expected_class=1
    [[ $((parse_errors + diagnostics)) -gt 0 ]] && actual_class=1
    if [[ "$expected_class" != "$actual_class" ]]; then
        mismatches=$((mismatches + 1))
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$fname_b64" "$errors" "$warnings" "$opts_b64" "$src_b64" "${msgs_b64:-.}" "${overlay_b64:-.}" >> "$1.mismatches.tsv"
    fi
done < "$1"
    printf '%s\t%s\n' "$total" "$mismatches" > "$1.count"
}

if [[ "${1:-}" == "--chunk" ]]; then
    WORK="$2"; replay_chunk "$3"; exit 0
fi

source "$REPO_ROOT/test/parity/shared/host_jobs.sh"
JOBS="${ELISA_INTERNAL_JOBS:-$(elisa_host_jobs)}"
rows="$(wc -l < "$WORK/deduped.tsv" | tr -d ' ')"
per_chunk=$(( (rows + JOBS - 1) / JOBS )); [[ "$per_chunk" -gt 0 ]] || per_chunk=1
mkdir -p "$WORK/chunks"
split -l "$per_chunk" "$WORK/deduped.tsv" "$WORK/chunks/c."
find "$WORK/chunks" -name 'c.??' -print0 \
  | xargs -0 -P "$JOBS" -n 1 env RPT="$RPT" REPO_ROOT="$REPO_ROOT" ELISACORE_BIN="$ELISACORE_BIN" ELISA_CORE="$ELISA_CORE" bash "$0" --chunk "$WORK"
total=0; mismatches=0
: > "$WORK/mismatches.tsv"
for chunk in "$WORK"/chunks/c.??; do   # `c.??` only: the side files are c.??.count/.mismatches
    [[ -f "$chunk.count" ]] || { echo "semantic internal diff FAILED: chunk $chunk produced no count (worker died)" >&2; exit 1; }
    IFS=$'\t' read -r ct cm < "$chunk.count"
    total=$((total + ct)); mismatches=$((mismatches + cm))
    cat "$chunk.mismatches.tsv" >> "$WORK/mismatches.tsv"
done

# Optional persistent dump for burn-down work (not part of the gate).
if [[ -n "${ELISA_INTERNAL_MISMATCH_OUT:-}" ]]; then
    cp "$WORK/mismatches.tsv" "$ELISA_INTERNAL_MISMATCH_OUT"
fi

if [[ "$mismatches" -gt "$baseline" ]]; then
    echo "semantic internal diff FAILED: $mismatches/$total mismatches exceeds baseline $baseline" >&2
    echo "first 20 mismatching sources:" >&2
    head -20 "$WORK/mismatches.tsv" | while IFS=$'\t' read -r f e w o s m ov; do
        echo "--- expected errors=$e warnings=$w opts=$(printf '%s' "$o" | openssl base64 -d -A)" >&2
        [[ "${ov:-.}" == "." ]] || echo "    guest layout: $(printf '%s' "$ov" | openssl base64 -d -A)" >&2
        printf '%s' "$s" | openssl base64 -d -A | head -12 >&2
        echo >&2
    done
    exit 1
fi
if [[ "$mismatches" -lt "$baseline" ]]; then
    echo "semantic internal diff: IMPROVED to $mismatches/$total (baseline $baseline) — commit the new baseline: echo $mismatches > test/fixtures/semantic_internal.baseline" >&2
fi
echo "semantic internal diff OK: $mismatches/$total mismatches (baseline $baseline)" >&2
