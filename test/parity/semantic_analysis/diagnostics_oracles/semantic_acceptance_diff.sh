#!/usr/bin/env bash
# Replay every end-to-end stage0 semantic test source through stage1 and require
# agreement on whether analysis is clean or emits at least one error/warning.
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
# The Stage0 tree is ELISA_CORE, else the checkout that holds ELISACORE_BIN
# (<core>/compiler/bin/elisac), else the Elisa-core checkout beside this repository.
if [[ -z "${ELISA_CORE:-}" && -n "${ELISACORE_BIN:-}" && -x "$ELISACORE_BIN" ]]; then
    ELISA_CORE="$(cd -- "$(dirname -- "$ELISACORE_BIN")/../.." && pwd)"
fi
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
ORACLE_DIR="$ELISA_CORE/compiler"
if [[ "${1:-}" == "--chunk" ]]; then
    WORK="$2"
else
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT INT TERM HUP
fi
ORACLE="$WORK/oracle.tsv"
MISMATCHES="$WORK/mismatches.tsv"

export ELISA_CORE REPO_ROOT
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"

# A currently failing stage0 test may still emit a complete oracle. Treat the
# emitted denominator as authoritative; the inventory gate checks its coverage.
if [[ "${1:-}" != "--chunk" ]]; then
(cd "$ORACLE_DIR" && ELISA_SEMANTIC_PARITY_OUT="$ORACLE" go test ./test/semantic -count=1 >/dev/null 2>&1) || true
case_count="$(wc -l < "$ORACLE" | tr -d ' ')"
[[ "$case_count" -gt 0 ]] || {
    echo "semantic acceptance diff FAILED: stage0 emitted no oracle cases" >&2
    exit 1
}
fi

# Trusted-stdlib basenames (mirrors semantic/permissions_validation.go's runtimeStdBaseNames):
# a source with one of these names, or living under an elisacore_std/ directory, is exempt
# from user-only passes (raw-atomic-surface removal). Replayed via a `# std` header.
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

# Stage1 intentionally rejects several legacy runtime fixtures that Stage0 accepts only
# because its unit tests do not enforce pointer/effect permissions. Keep these exact test
# names visible as a safety-tightening allowlist, and require the expected diagnostics to
# remain present. This is not a generic acceptance waiver: any new fixture or different
# diagnostic still fails the parity gate.
known_stage1_stricter_reason() {
    case "$1" in
        TestAnalyzeStage1RuntimeFileAcceptsShapeTypedWrappers|\
        TestAnalyzeArenaRuntimeFile|\
        TestAnalyzeContextRuntimeFile|\
        TestAnalyzePinsArenaBuiltinPermissionContracts|\
        TestAnalyzeStrictUnsafePinsArenaPointerCastsAsTrustedInternals|\
        TestAnalyzePinsArenaHeapPointerContracts|\
        TestAnalyzeStrictUnsafeHeapFixedBufferCastsStayInternal|\
        TestAnalyzePinsCollectionsDictContracts|\
        TestAnalyzeStrictUnsafeCollectionsCastsStayInternal|\
        TestAnalyzePinsStoresHeapPointerContracts|\
        TestAnalyzePinsRuntimePreludeBuiltinExternPermissionContracts|\
        TestAnalyzePinsRuntimePreludeHeapPointerContracts|\
        TestAnalyzePinsRuntimeStage1BuiltinPermissionContracts)
            # stage0's copy of runtime.elisa lends &perm_arena to int_to_string_into /
            # char_to_string_into, which allocate from perm_arena by name (borrow exclusivity,
            # check_call_argument_exclusivity_globals.elisa); this repo's copy waives it with
            # `trusted Unsafe.Alias`.
            printf '%s' 'pointer cast requires can\[Unsafe\]|mutable alias requires can\[Unsafe\]|warning: struct .* avoidable padding|warning: call to .* requires can\[Unsafe\]|writes global "perm_arena" while the caller lends it as &perm_arena'
            ;;
        # Stage0 accepts `part: view[i32] = values[1:3]; return part` with `values: i32[4]`
        # by value: the view points into the callee frame. Linked and run, the caller reads
        # garbage (rc=1 where 20 is expected), so this is a stage0 hole, not a stage1 bug.
        TestAnalyzeAcceptsViewAliasForArraySlices)
            printf '%s' 'view of local "part" escapes via return; the array dies at scope exit'
            ;;
        *) printf '' ;;
    esac
}

# PARALLEL (Phase T, 2026-09-06): the oracle is split into ELISA_ACCEPT_JOBS chunks (default =
# core count), each replayed by a re-entry of this script (`--chunk <work> <file>`) that
# writes `<file>.mismatches`; the parent concatenates in chunk order (deterministic report).
replay_chunk() {
    local MISMATCHES="$1.mismatches"
    : > "$MISMATCHES"
while IFS=$'\t' read -r name expected_errors expected_warnings encoded_filename encoded_source; do
    filename="$(printf '%s' "$encoded_filename" | openssl base64 -d -A 2>/dev/null)"
    header=""
    # Go tests replay source snippets under synthetic names unless a test specifically
    # exercises a real user-file path. Mirror Stage0's path-gated diagnostic behavior.
    [[ "$name" == TestAnalyzeRejectsInternalRuntimeCarrierTypesInUserFiles ]] || header=$'# nopath\n'
    [[ "$name" == TestAnalyzeStrict* ]] && header+=$'# strict\n'
    is_runtime_std "$filename" && header+=$'# std\n'
    out="$({ printf '%s' "$header"; printf '%s' "$encoded_source" | openssl base64 -d -A; } | "$RPT")"
    parse_errors="$(printf '%s\n' "$out" | awk '$1 == "P" && v == "" { v = $2 } END { print v }')"
    diagnostics="$(printf '%s\n' "$out" | awk '$1 == "D" && v == "" { v = $2 } END { print v }')"
    [[ -n "$parse_errors" ]] || parse_errors=999999
    [[ -n "$diagnostics" ]] || diagnostics=999999
    expected_class=0
    actual_class=0
    [[ $((expected_errors + expected_warnings)) -gt 0 ]] && expected_class=1
    [[ $((parse_errors + diagnostics)) -gt 0 ]] && actual_class=1
    stricter_reason="$(known_stage1_stricter_reason "$name")"
    if [[ -n "$stricter_reason" && "$expected_class" -eq 0 && "$actual_class" -eq 1 && "$parse_errors" -eq 0 && "$diagnostics" -gt 0 ]]; then
        unexpected="$(printf '%s\n' "$out" | awk '$1 == "D" { in_diags=1; next } in_diags { print }' | grep -Ev "$stricter_reason" || true)"
        if [[ -z "$unexpected" ]]; then
            continue
        fi
    fi
    if [[ "$expected_class" != "$actual_class" ]]; then
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$expected_errors" "$expected_warnings" "$parse_errors" "$diagnostics" "$encoded_source" >> "$MISMATCHES"
    fi
done < "$1"
}

if [[ "${1:-}" == "--chunk" ]]; then
    WORK="$2"; replay_chunk "$3"; exit 0
fi

source "$REPO_ROOT/test/parity/shared/host_jobs.sh"
JOBS="${ELISA_ACCEPT_JOBS:-$(elisa_host_jobs)}"
per_chunk=$(( (case_count + JOBS - 1) / JOBS )); [[ "$per_chunk" -gt 0 ]] || per_chunk=1
mkdir -p "$WORK/chunks"
split -l "$per_chunk" "$ORACLE" "$WORK/chunks/c."
find "$WORK/chunks" -name 'c.??' -print0 \
  | xargs -0 -P "$JOBS" -n 1 env RPT="$RPT" REPO_ROOT="$REPO_ROOT" ELISACORE_BIN="$ELISACORE_BIN" ELISA_CORE="$ELISA_CORE" bash "$0" --chunk "$WORK"
: > "$MISMATCHES"
for chunk in "$WORK"/chunks/c.??; do   # `c.??` only: the side files are c.??.count/.mismatches
    [[ -f "$chunk.mismatches" ]] || { echo "semantic acceptance diff FAILED: chunk $chunk produced no result (worker died)" >&2; exit 1; }
    cat "$chunk.mismatches" >> "$MISMATCHES"
done

mismatch_count=0
[[ -f "$MISMATCHES" ]] && mismatch_count="$(wc -l < "$MISMATCHES" | tr -d ' ')"
if [[ "$mismatch_count" -ne 0 ]]; then
    echo "semantic acceptance diff FAILED: $mismatch_count/$case_count stage0 cases disagree" >&2
    cut -f1-5 "$MISMATCHES" >&2
    exit 1
fi

echo "semantic acceptance diff OK: $case_count/$case_count stage0 end-to-end cases agree" >&2
