#!/usr/bin/env bash
# `-emit test` builds its test runner in a new private folder under $TMPDIR, as stage0's
# os.MkdirTemp does, and removes it again. A build sandbox that allows writing only to
# the folder it names in TMPDIR can then run tests.
#
# Cases:
#   * TMPDIR names a folder that cannot be written: -emit test stops with a message
#     naming TMPDIR. This is what shows the runner is built there and not in /tmp.
#   * TMPDIR names a fresh folder whose name has a space: the test passes, and the
#     folder is empty afterwards.
#   * TMPDIR ends in slashes: the test passes.
#   * TMPDIR is not set: the runner is built in /tmp, and the test passes.
#
# The first and last cases run the product directly. The wrapper checks clang's linker
# with the same TMPDIR before it starts the product, and clang needs a writable one
# (and on macOS, without TMPDIR, uses a folder other than /tmp), so through the wrapper
# those cases would test the wrapper instead of -emit test.
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
export ELISA_CORE REPO_ROOT
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"

WORK="$(mktemp -d)" || exit 1
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

cat > "$WORK/one_test.elisa" <<'PROGRAM'
@test
def checks_one() -> void:
    return
PROGRAM

# Run -emit test with TMPDIR set to $1; the report goes to $WORK/report, the status to $status.
run_with_tmpdir() {
    TMPDIR="$1" bash "$REPO_ROOT/scripts/elisac_stage1.sh" -emit test "$WORK/one_test.elisa" \
        >"$WORK/report" 2>"$WORK/stderr"
    status=$?
}

# The same, running the product with the environment the wrapper would give it.
# $1 is an `env` option or assignment that sets up TMPDIR.
run_product() {
    env "$1" ELISA_STAGE1_ROOT="$REPO_ROOT" ELISA_STAGE1_SELF="$REPO_ROOT/bin/elisac-stage1" \
        ELISA_LLVM_BIN_DIR="${ELISA_LLVM_BIN_DIR:-$("${LLVM_CONFIG:-llvm-config}" --bindir)}" \
        ELISA_RUNTIME_OBJ="$REPO_ROOT/build/runtime/elisacore_runtime.o" \
        "$REPO_ROOT/bin/elisac-stage1" -emit test "$WORK/one_test.elisa" >"$WORK/report" 2>"$WORK/stderr"
    status=$?
}

passed_one() {
    [[ "$status" -eq 0 ]] && grep -Eq '^\[ SUMMARY +\] 1 test\(s\) selected; passed=1 skipped=0 failed=0$' "$WORK/report"
}

# Root may write into a locked folder, but nobody can create a folder below a file.
mkdir "$WORK/locked"
chmod 500 "$WORK/locked"
: > "$WORK/a_file"
for unwritable in "$WORK/a_file" "$WORK/locked"; do
    [[ "$unwritable" != "$WORK/locked" || "$(id -u)" -ne 0 ]] || continue
    run_product TMPDIR="$unwritable"
    if [[ "$status" -eq 0 ]] || ! grep -q "could not create a scratch folder in the temporary directory (TMPDIR)" "$WORK/stderr"; then
        fail "TMPDIR=${unwritable##*/}, where nothing can be written, must stop -emit test (status $status)"
        tail -n 4 "$WORK/stderr"
    fi
done

mkdir "$WORK/scratch space"
run_with_tmpdir "$WORK/scratch space"
if ! passed_one; then
    fail "a TMPDIR whose name has a space must work (status $status)"
    tail -n 4 "$WORK/report" "$WORK/stderr"
fi
leftover="$(ls -A "$WORK/scratch space")"
[[ -z "$leftover" ]] || fail "-emit test left files in TMPDIR: $leftover"

mkdir "$WORK/trailing"
run_with_tmpdir "$WORK/trailing//"
passed_one || fail "a TMPDIR ending in slashes must work (status $status)"

run_product -uTMPDIR
passed_one || fail "without TMPDIR the runner must be built in /tmp (status $status)"

if [[ "$failures" -ne 0 ]]; then
    echo "emit_test_tmpdir_smoke: $failures failure(s)"
    exit 1
fi
echo "emit_test_tmpdir_smoke: ok"
