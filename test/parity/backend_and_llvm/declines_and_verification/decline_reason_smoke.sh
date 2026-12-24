#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Each function that the backend declines has a note with the file, the line and the columns of the
# part it has no native code for, and the reason in words with the types of the program. It once named
# the function, a line and "binary expression".
#
# Usage: test/parity/backend_and_llvm/declines_and_verification/decline_reason_smoke.sh   (ELISAC overrides bin/elisac-stage1)
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISAC="${ELISAC:-$REPO_ROOT/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/decline-reason.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "decline reason smoke FAIL: $*" >&2; exit 1; }

# Compile FILE, which must be declined with a note that begins with PLACE and holds TEXT.
expect_note() {
    local file="$1" place="$2" text="$3"
    if "$ELISAC" -emit obj -o "$work/program.o" "$file" > "$work/out.txt" 2>&1; then fail "$file was accepted"; fi
    grep -F "$place" "$work/out.txt" | grep -qF "$text" || fail "no note with '$place' and '$text' in: $(grep -v 'warning:' "$work/out.txt")"
}

fixtures="$REPO_ROOT/test/fixtures/backend/decline_line"
expect_note "$fixtures/no_include.elisa" "no_include.elisa:6:" "\`bad\` is declined: this binary expression has no native code: its left side is a value of type \`"
expect_note "$fixtures/included_runtime.elisa" "included_runtime.elisa:8:" "\`bad\` is declined: this binary expression has no native code"

cat > "$work/started.elisa" <<'EOF'
def first() -> i64?:
    7

global held: mutable i64? = first()

def main() -> i32:
    0
EOF
expect_note "$work/started.elisa" "started.elisa:4:" "its value is not known before the program runs"

echo "decline reason smoke OK: declines name their place and their reason"
