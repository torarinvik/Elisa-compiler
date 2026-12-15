#!/usr/bin/env bash
# Native include expansion must fail closed: a missing root or included file is a compiler
# error with a diagnostic, never an empty request or a fallback to the unexpanded source.
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
BIN="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$BIN" || exit $?
[[ -x "$BIN" ]] || { echo "include-read-failure FAIL: no stage1 binary" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

expect_failure_with_diagnostic() {
    local label="$1" source="$2" output="$3" rc
    local stdout="$WORK/$label.stdout" stderr="$WORK/$label.stderr"
    set +e
    "$BIN" -o "$output" "$source" >"$stdout" 2>"$stderr"
    rc=$?
    set -e
    if [[ "$rc" -eq 0 ]]; then
        echo "include-read-failure FAILED: $label was accepted" >&2
        return 1
    fi
    if ! grep -q 'could not read source or included file' "$stderr"; then
        echo "include-read-failure FAILED: $label had no read diagnostic" >&2
        sed -n '1,20p' "$stderr" >&2
        return 1
    fi
    if [[ -e "$output" ]]; then
        echo "include-read-failure FAILED: $label wrote an output object" >&2
        return 1
    fi
}

expect_failure_with_diagnostic root "$WORK/missing.elisa" "$WORK/root.o" || exit 1

cat >"$WORK/with-missing-include.elisa" <<EOF
include "$WORK/missing-include.elisa"

def main() -> int:
    return 0
EOF
expect_failure_with_diagnostic include "$WORK/with-missing-include.elisa" "$WORK/include.o" || exit 1

# The diagnostic starts with the position of the failing `include`, in the file that holds it,
# and names the file that could not be read. Positions name a file with its symlinks resolved.
RESOLVED_WORK="$(cd -- "$WORK" && pwd -P)"
expect_message() {
    local label="$1" expected="$2" actual
    actual="$(cat "$WORK/$label.stderr")"
    if [[ "$actual" != "$expected" ]]; then
        echo "include-read-failure FAILED: $label printed" >&2
        printf '  %s\ninstead of\n  %s\n' "$actual" "$expected" >&2
        return 1
    fi
}
# A top source file that cannot be read has no `include` to point at.
expect_message root "error: could not read source or included file from $WORK/missing.elisa: cannot read $WORK/missing.elisa" || exit 1
expect_message include "$RESOLVED_WORK/with-missing-include.elisa:1:1: could not read source or included file: cannot read $WORK/missing-include.elisa" || exit 1

# A nested failure is reported in the file with the failing `include`, not in the top file.
# The directives before and after it make sure its own line is the one that is counted.
echo 'def helper() -> int: return 1' >"$WORK/readable.elisa"
cat >"$WORK/nested-parent.elisa" <<EOF
include "./readable.elisa"

  include "./deeply-missing.elisa"
include "./also-missing.elisa"
EOF
cat >"$WORK/with-nested-missing-include.elisa" <<EOF
include "./nested-parent.elisa"
def main() -> int:
    return 0
EOF
NESTED_MESSAGE="$RESOLVED_WORK/nested-parent.elisa:3:3: could not read source or included file: cannot read $WORK/deeply-missing.elisa"
expect_failure_with_diagnostic nested "$WORK/with-nested-missing-include.elisa" "$WORK/nested.o" || exit 1
expect_message nested "$NESTED_MESSAGE" || exit 1

# A refused path names no file; the position alone says which `include` is wrong.
printf 'include "./readable.elisa\0ignored"\n' >"$WORK/with-nul-in-include.elisa"
expect_failure_with_diagnostic refused "$WORK/with-nul-in-include.elisa" "$WORK/refused.o" || exit 1
expect_message refused "$RESOLVED_WORK/with-nul-in-include.elisa:1:1: could not read source or included file" || exit 1

# `-emit deps` walks the same includes and prints the same message. It walks them twice, once
# to read the request and once for its report, so the message may appear more than once.
if "$BIN" -emit deps "$WORK/with-nested-missing-include.elisa" >/dev/null 2>"$WORK/deps.repeated"; then
    echo "include-read-failure FAILED: -emit deps accepted a missing include" >&2
    exit 1
fi
sort -u "$WORK/deps.repeated" >"$WORK/deps.stderr"
expect_message deps "$NESTED_MESSAGE" || exit 1

echo "include-read-failure OK: missing roots and includes are diagnosed, located and produce no object"
