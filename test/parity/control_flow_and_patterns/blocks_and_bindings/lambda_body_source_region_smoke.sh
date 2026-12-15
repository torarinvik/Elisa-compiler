#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
python3 "$ROOT/test/proofs/parser/marker_owner_identity/check_lambda_arrow_body_source_region.py"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
source "$ROOT/test/parity/shared/run_timeout.sh"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-lambda-body-source.XXXXXX")"
cleanup() {
    rm -rf -- "$WORK"
}
trap cleanup EXIT

run_fixture() {
    local optimization="$1" fixture="$2" expected="$3"
    local label="$(basename "$fixture" .elisa)"
    local log="$WORK/$label-O$optimization.log"
    if ! "$STAGE1" -emit exe "-O$optimization" -o "$WORK/native" "$ROOT/$fixture" >"$log" 2>&1; then
        cat "$log" >&2
        echo "lambda body source region smoke FAIL: compile $label at O$optimization" >&2
        return 1
    fi

    local got
    if elisa_run_timeout 10 "$WORK/native" >"$WORK/run.log" 2>&1; then
        got=0
    else
        got=$?
    fi
    if [[ "$got" != "$expected" ]]; then
        cat "$WORK/run.log" >&2
        echo "lambda body source region smoke FAIL: $label at O$optimization exited $got, expected $expected" >&2
        return 1
    fi
}

for optimization in 0 2; do
    run_fixture "$optimization" test/fixtures/backend/lambda_body_source/plain_arrow.elisa 17
    run_fixture "$optimization" test/fixtures/backend/lambda_body_source/plain_block.elisa 17
    run_fixture "$optimization" test/fixtures/backend/lambda_body_source/fallible_arrow.elisa 14
    run_fixture "$optimization" test/fixtures/backend/lambda_body_source/fallible_block.elisa 14
    run_fixture "$optimization" test/fixtures/backend/lambda_body_source/immediate_capture.elisa 32
done

# An immediate closure must keep its captured environment and closure on the stack.
"$STAGE1" -emit llvm -O0 -o "$WORK/immediate.ll" "$ROOT/test/fixtures/backend/lambda_body_source/immediate_capture.elisa"
for function in add_offset add_borrowed_offset add_argument; do
    if ! awk -v function_name="$function" '
        /^define / && index($0, "@" function_name "(") { body = 1 }
        body && /lambda[.]env.*alloca/ { environment = 1 }
        body && /lambda[.]closure.*alloca/ { closure = 1 }
        body && /call .*@malloc\(/ { heap = 1 }
        /^}/ { body = 0 }
        END { exit (!environment || !closure || heap) }
    ' "$WORK/immediate.ll"; then
        echo "$function must allocate its immediate closure environment and closure on the stack" >&2
        exit 1
    fi
done

echo "lambda arrow and block body source region smoke OK at O0/O2"
