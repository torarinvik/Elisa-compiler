#!/usr/bin/env bash
# Whether a line comes from a directory named like the standard library is told by the tables of
# src/lexer/lexer_line_map_cache.elisa. library_lines.elisa compares each answer with the one that
# reading the whole map gives, for maps that are unordered, malformed, empty or too long.
set -u
root="$(cd "$(dirname "$0")/../../../.." && pwd)"
bin="${ELISAC_STAGE1:-$root/bin/elisac-stage1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/library_lines.XXXXXX")"
trap 'rm -rf "$work"' EXIT
if ! ELISACORE_STD_INTERNALS=1 "$bin" -permissive -emit exe -o "$work/library_lines" "$root/test/parity/lexer_and_parser/lexer/library_lines.elisa" > "$work/err" 2>&1; then
    echo "library_lines_smoke FAIL: compile"; grep -v "warning:" "$work/err" | head -20; exit 1
fi
"$work/library_lines"
status=$?
[ "$status" -eq 0 ] || { echo "library_lines_smoke FAIL: check $status of library_lines.elisa"; exit 1; }
echo "library_lines_smoke PASS"
