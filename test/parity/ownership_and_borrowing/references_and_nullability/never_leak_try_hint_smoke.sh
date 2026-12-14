#!/usr/bin/env bash
# -Wnever-leak hints for a binding whose value is `try CALL`: the parser keeps no node for `try`,
# so the hint used to split the statement after the keyword and suggest `second: i64 = try` with
# the block below it, which does not parse. The keyword now stays with the value: the header
# ends at `=` and the block's last line starts with `try`. The suggested rewrite, applied
# verbatim, compiles without findings and runs.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WRAPPER="$REPO_ROOT/scripts/elisac_stage1.sh"
FIXTURE="$REPO_ROOT/test/fixtures/ownership/never_leak_try/try_binding.elisa"
fail() { printf 'never-leak try hint smoke FAILED: %s\n' "$1" >&2; exit 1; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-never-leak-try.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

output="$(bash "$WRAPPER" -Wnever-leak=strict -emit check "$FIXTURE" 2>&1)" || fail "the check failed: $output"
[[ "$output" == *"local \`first\` stays visible after its last use"* ]] || fail "no finding for \`first\`: $output"
printf '%s\n' "$output" | grep -qE '^ +second: i64 =$' || fail "the hint's header is not \`second: i64 =\`: $output"
printf '%s\n' "$output" | grep -qE '^ +try checked\(first \+ 1\)$' || fail "the hint's value does not start with \`try\`: $output"
if printf '%s\n' "$output" | grep -q '= try$'; then
    fail "a hint header still ends in \`try\`: $output"
fi

# Apply the hint: nest `first` in the block that binds `second`.
awk '
    /^    first: i64 = try checked\(start\)$/ { next }
    /^    second: i64 = try checked\(first \+ 1\)$/ {
        print "    second: i64 ="
        print "        first: i64 = try checked(start)"
        print "        try checked(first + 1)"
        next
    }
    { print }
' "$FIXTURE" > "$WORK/fixed.elisa"
fixed="$(bash "$WRAPPER" -Wnever-leak=strict -emit check "$WORK/fixed.elisa" 2>&1)" || fail "the rewrite does not compile: $fixed"
[[ "$fixed" != *"[-Wnever-leak]"* ]] || fail "the rewrite still draws findings: $fixed"
bash "$WRAPPER" -emit exe -o "$WORK/fixed" "$WORK/fixed.elisa" >"$WORK/build.log" 2>&1 || fail "cannot build the rewrite: $(cat "$WORK/build.log")"
"$WORK/fixed" || fail "the rewrite exited $?"
echo "never-leak try hint smoke OK"
