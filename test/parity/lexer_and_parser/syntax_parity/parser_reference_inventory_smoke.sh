#!/usr/bin/env bash
# Keep the parser-parity denominator tied to the stage0 oracle and prove every
# stage0 parser test that actually invokes parsing emits at least one replay case.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
# The Stage0 tree is ELISA_CORE, else the checkout that holds ELISACORE_BIN
# (<core>/compiler/bin/elisac), else the Elisa-core checkout beside this repository.
if [[ -z "${ELISA_CORE:-}" && -n "${ELISACORE_BIN:-}" && -x "$ELISACORE_BIN" ]]; then
    ELISA_CORE="$(cd -- "$(dirname -- "$ELISACORE_BIN")/../.." && pwd)"
fi
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
PARSER_DIR="$ELISA_CORE/compiler/src/parser"

[[ -d "$PARSER_DIR" ]] || {
    echo "parser reference inventory FAILED: missing $PARSER_DIR" >&2
    exit 1
}

test_count="$(rg -n '^func Test' "$PARSER_DIR" --glob '*_test.go' | wc -l | tr -d ' ')"
source_count="$(rg --files "$PARSER_DIR" --glob '*.go' | wc -l | tr -d ' ')"
[[ "$test_count" -gt 0 && "$source_count" -gt 0 ]] || {
    echo "parser reference inventory FAILED: tests=$test_count sources=$source_count" >&2
    exit 1
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
ORACLE="$WORK/oracle.tsv"
(cd "$ELISA_CORE/compiler" && ELISA_PARSER_PARITY_OUT="$ORACLE" go test ./src/parser -count=1 >/dev/null)

rg -n '^func Test[^ (]+' "$PARSER_DIR" --glob '*_test.go' -o \
    | sed -E 's/.*func (Test[^ (]+).*/\1/' | sort -u > "$WORK/all.txt"
cut -f1 "$ORACLE" | sed 's#/.*##' | sort -u > "$WORK/recorded.txt"
comm -23 "$WORK/all.txt" "$WORK/recorded.txt" > "$WORK/unrecorded.txt"

# These tests do not parse source: some construct ASTs/machine arms directly and the
# rest exercise parser helper functions over synthetic trees or token streams. Every
# other parser-package test must hit the recorder. Keep this explicit: a newly added
# source-parsing test must not silently disappear from the differential denominator.
# A source-parsing test that calls the parser directly instead of through the recorder
# is listed separately, each with the Stage1 smoke that replays the same source.
printf '%s\n' \
    TestAutoRegionFieldPlansConcurrentPublication \
    TestAutoRegionFieldPlansPreserveReachableNodes \
    TestAutoRegionForwardingKeepsShadowedConstructors \
    TestAutoRegionMemoPreservesTailContext \
    TestAutoRegionMixedBlocksAndFreshInvocation \
    TestAutoRegionNestedExprBlocks \
    TestBoundedCommaEstimateStillParsesLongCall \
    TestEstimateCommaSeparatedCountStopsAtColon \
    TestFormatCallWithDoExprBlockArg \
    TestMachineCallInAssignmentTargetDrivesCapture \
    TestMachineCallInCompoundAssignmentsDrivesCapture \
    TestMachineCallInGetRecoveryDrivesCapture \
    TestMachineCallInLambdaBodyDrivesCapture \
    TestMachineCallInMatchArmDrivesCapture \
    TestMachineCallInValueBlockStatementDrivesCapture \
    TestMachineDrivenRootInGetRecoveryIsCollected \
    TestMachineElifTransitionLoweringPreservesContinuation \
    TestMachinePayloadPredicateWalksAggregate \
    TestMachineTransitionCopiesShadowingArmLocal \
    TestMachineTransitionLeavesArmLocalScopeBeforePayloadStore \
    TestPeekKindMatchesCurrentAtBoundaries \
    TestSyntaxTraceTokenReadChannelsAreClosed \
    TestSyntaxTraceTracksSpeculationEOFAndRecovery \
    TestUnbracketedPermissionRefsDoNotEstimateToEOF \
    > "$WORK/non_parser_tests.txt"
# Source-parsing tests that bypass the recorder, and the Stage1 smoke covering each:
#   TestOptionalBorrowWrongSuffixOrderNamesTheFix  optional_borrow_smoke.sh (`T?&` diagnostic)
#   TestParenthesizedConditionalBeforeComprehensionFilter  the differential case
#                                                  array_fills/comprehension_bound_call_result.elisa
#   TestArenaTypeIsRefusedInUserSource, TestArenaTypeIsAllowedInStandardLibrarySource
#                                                  std_internals_refused_smoke.sh
#   TestEnumValueConversionSurvivesPrefixReplay    the diagnostics fixture
#                                                  constants_and_constructors/const_enum_from_value.neg.elisa
printf '%s\n' \
    TestArenaTypeIsAllowedInStandardLibrarySource \
    TestArenaTypeIsRefusedInUserSource \
    TestEnumValueConversionSurvivesPrefixReplay \
    TestOptionalBorrowWrongSuffixOrderNamesTheFix \
    TestParenthesizedConditionalBeforeComprehensionFilter \
    > "$WORK/unrecorded_parser_tests.txt"
sort -u "$WORK/non_parser_tests.txt" "$WORK/unrecorded_parser_tests.txt" > "$WORK/expected_unrecorded.txt"
if ! diff -u "$WORK/expected_unrecorded.txt" "$WORK/unrecorded.txt" >/dev/null; then
    echo "parser reference inventory FAILED: unrecorded parser tests changed:" >&2
    diff -u "$WORK/expected_unrecorded.txt" "$WORK/unrecorded.txt" >&2 || true
    exit 1
fi

recorded_test_count="$(wc -l < "$WORK/recorded.txt" | tr -d ' ')"
case_count="$(wc -l < "$ORACLE" | tr -d ' ')"
non_parser_count="$(wc -l < "$WORK/non_parser_tests.txt" | tr -d ' ')"
bypassing_count="$(wc -l < "$WORK/unrecorded_parser_tests.txt" | tr -d ' ')"
echo "parser reference inventory OK: $recorded_test_count/$test_count parsing tests recorded as $case_count cases across $source_count Go files ($non_parser_count non-source-parser tests, $bypassing_count recorder-bypassing parser tests)" >&2
