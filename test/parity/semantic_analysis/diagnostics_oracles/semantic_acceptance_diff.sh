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
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
ORACLE="$WORK/oracle.tsv"
export ELISA_CORE REPO_ROOT
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
source "$REPO_ROOT/test/parity/shared/host_jobs.sh"

# A currently failing stage0 test may still emit a complete oracle. Treat the
# emitted denominator as authoritative; the inventory gate checks its coverage.
(cd "$ORACLE_DIR" && ELISA_SEMANTIC_PARITY_OUT="$ORACLE" go test ./test/semantic -count=1 >/dev/null 2>&1) || true
case_count="$(wc -l < "$ORACLE" | tr -d ' ')"
[[ "$case_count" -gt 0 ]] || {
    echo "semantic acceptance diff FAILED: stage0 emitted no oracle cases" >&2
    exit 1
}

# Each oracle row is: test name, Stage0's error and warning counts, the base64 file name and
# the base64 source. The reporter reads the source with the header lines that select Stage0's
# analysis modes for that test, and the case agrees when both sides are clean or both report.
# One reporter process per case, on ELISA_ACCEPT_JOBS threads; mismatches keep oracle order.
RPT="$RPT" ORACLE="$ORACLE" JOBS="${ELISA_ACCEPT_JOBS:-$(elisa_host_jobs)}" python3 - <<'PYEOF'
import base64, binascii, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

REPORTER, ORACLE, JOBS = os.environ["RPT"], os.environ["ORACLE"], max(1, int(os.environ["JOBS"]))
NOT_FOUND = 999999

# Stage0 analyses these runtime and standard library files in its std mode.
RUNTIME_STD_FILES = frozenset("""
    allocator.elisa arena.elisa arena_alloc_realloc.elisa arena_collection_stacks.elisa
    arena_defaults_and_pointers.elisa arena_format.elisa arena_lifecycle.elisa
    arena_region_blocks.elisa arena_region_cache.elisa collections.elisa
    collections_array_algorithms.elisa collections_dict.elisa collections_hashing.elisa
    collections_index_map.elisa collections_inline_vec_flags.elisa collections_set.elisa
    elisacore_json.elisa elisacore_json_handles.elisa elisacore_json_lex.elisa
    elisacore_json_parse.elisa elisacore_json_values.elisa elisacore_parse_float.elisa
    elisacore_parse_float_algorithms.elisa elisacore_regex.elisa elisacore_regex_automaton.elisa
    elisacore_regex_search.elisa elisacore_runtime_string_views.elisa debug_referee.elisa deque.elisa
    elisacore_concurrency_threads.elisa elisacore_concurrency_pool.elisa
    elisacore_concurrency_tasks.elisa elisacore_concurrency_await.elisa
    elisacore_runtime.elisa elisacore_runtime_concurrency.elisa elisacore_runtime_prelude.elisa
    elisacore_runtime_strings.elisa elisacore_runtime_system_bridge.elisa heap.elisa names.elisa
    native_runtime_support.elisa runtime.elisa stores.elisa stores_core.elisa
    stores_packed_dense.elisa stores_packed_encoding.elisa stores_packed_sparse.elisa
    stores_rows.elisa stores_types.elisa test.elisa
""".split())

# Tests where Stage1 is known to be stricter than Stage0: a clean Stage0 case that Stage1 rejects
# only with diagnostics matching the pattern still agrees.
RUNTIME_STRICTER = (r"pointer cast requires can\[Unsafe\]|mutable alias requires can\[Unsafe\]"
                    r"|warning: struct .* avoidable padding|warning: call to .* requires can\[Unsafe\]"
                    r'|writes global "perm_arena" while the caller lends it as &perm_arena')
KNOWN_STRICTER = dict.fromkeys((
    "TestAnalyzeStage1RuntimeFileAcceptsShapeTypedWrappers", "TestAnalyzeArenaRuntimeFile",
    "TestAnalyzeContextRuntimeFile", "TestAnalyzePinsArenaBuiltinPermissionContracts",
    "TestAnalyzeStrictUnsafePinsArenaPointerCastsAsTrustedInternals",
    "TestAnalyzePinsArenaHeapPointerContracts",
    "TestAnalyzeStrictUnsafeHeapFixedBufferCastsStayInternal",
    "TestAnalyzePinsCollectionsDictContracts", "TestAnalyzeStrictUnsafeCollectionsCastsStayInternal",
    "TestAnalyzePinsStoresHeapPointerContracts",
    "TestAnalyzePinsRuntimePreludeBuiltinExternPermissionContracts",
    "TestAnalyzePinsRuntimePreludeHeapPointerContracts",
    "TestAnalyzePinsRuntimeStage1BuiltinPermissionContracts",
), re.compile(RUNTIME_STRICTER.encode()))
KNOWN_STRICTER["TestAnalyzeAcceptsViewAliasForArraySlices"] = re.compile(
    rb'view of local "part" escapes via return; the array dies at scope exit')
# Tests whose program Stage0 refuses and Stage1 accepts on purpose, with the reason.
KNOWN_MORE_PERMISSIVE = {
    "TestAnalyzeAliasRefinementInvalidatesAfterRootAssignment":
        "`alias: Box&? = box` is a value of its own, so `box <- null` leaves what a test of alias proved",
}
BLANKS = re.compile(rb"[ \t]+")


def decoded(text):
    try:
        return base64.b64decode(text, validate=True)
    except (binascii.Error, ValueError):
        return b""


def is_runtime_std(filename):
    folder = os.path.dirname(filename)
    return (folder == "elisacore_std" or folder.endswith("/elisacore_std")
            or os.path.basename(filename) in RUNTIME_STD_FILES)


def header_for(name, filename):
    """The leading comment lines that select Stage0's analysis modes for this test."""
    header = "" if name == "TestAnalyzeRejectsInternalRuntimeCarrierTypesInUserFiles" else "# nopath\n"
    if name.startswith("TestAnalyzeStrict"):
        header += "# strict\n"
    if is_runtime_std(filename):
        header += "# std\n"
    return header.encode()


def first_count(lines, label):
    """The second field of the first line whose first field is LABEL, as an int."""
    for line in lines:
        fields = BLANKS.split(line.strip(b" \t"))
        if fields[0] == label and len(fields) > 1 and fields[1]:
            return int(fields[1]) if fields[1].isdigit() else 0
    return NOT_FOUND


def mismatch(row):
    """The mismatch line for one oracle row, or None when Stage1 agrees."""
    name, expected_errors, expected_warnings, encoded_filename, encoded_source = row
    filename = decoded(encoded_filename).decode("utf-8", "surrogateescape")
    stdin = header_for(name, filename) + decoded(encoded_source)
    report = subprocess.run([REPORTER], input=stdin, stdout=subprocess.PIPE).stdout.rstrip(b"\n")
    lines = report.split(b"\n")
    parse_errors, diagnostics = first_count(lines, b"P"), first_count(lines, b"D")
    expected_class = int(expected_errors) + int(expected_warnings) > 0
    actual_class = parse_errors + diagnostics > 0
    stricter = KNOWN_STRICTER.get(name)
    if stricter is not None and not expected_class and actual_class and parse_errors == 0 and diagnostics > 0:
        # The lines after the diagnostic count, as `awk '$1 == "D" {on=1; next} on'` prints them.
        counted = [BLANKS.split(line.strip(b" \t"))[0] == b"D" for line in lines]
        first = counted.index(True) if True in counted else len(lines)
        reported = [line for line, count in zip(lines[first:], counted[first:]) if not count]
        if all(line == b"" for line in reported if not stricter.search(line)):
            return None
    if name in KNOWN_MORE_PERMISSIVE and expected_class and not actual_class:
        return None
    if expected_class != actual_class:
        return "\t".join((name, expected_errors, expected_warnings, str(parse_errors), str(diagnostics), encoded_source))
    return None


with open(ORACLE, encoding="utf-8", newline="\n") as oracle:
    rows = [line[:-1].split("\t", 4) for line in oracle if line.endswith("\n")]
with ThreadPoolExecutor(max_workers=JOBS) as pool:
    mismatches = [line for line in pool.map(mismatch, rows) if line is not None]
if mismatches:
    print(f"semantic acceptance diff FAILED: {len(mismatches)}/{len(rows)} stage0 cases disagree", file=sys.stderr)
    for line in mismatches:
        print("\t".join(line.split("\t")[:5]), file=sys.stderr)
    sys.exit(1)
print(f"semantic acceptance diff OK: {len(rows)}/{len(rows)} stage0 end-to-end cases agree", file=sys.stderr)
PYEOF
