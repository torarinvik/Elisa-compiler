#!/usr/bin/env bash
# ELISA_DIAGNOSTIC_FORMAT=human labels each diagnostic with its severity and shows the
# source line with a caret under the span, for semantic and parse errors alike. Without the
# variable, the output keeps stage0's `PATH:LINE:COL: MESSAGE` shape that parity compares.
# gate-reporter: none
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
source "$ROOT/test/parity/shared/run_timeout.sh"
# Canonical, because diagnostics name the resolved path (/private/var on macOS).
WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/elisa-human-diagnostics.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

printf 'def main() -> i64:\n\tcount: i64 = "three"\n\t0\n' > "$WORK/semantic.elisa"
printf 'def main() -> i64\n    0\n' > "$WORK/parse.elisa"

check() {
    elisa_run_timeout 29 "$ROOT/scripts/elisac_stage1.sh" -emit check "$1" 2>&1 && return 1
    return 0
}

fail() {
    echo "human diagnostic format: $1" >&2
    printf '%s\n' "$2" >&2
    exit 1
}

plain="$(check "$WORK/semantic.elisa")" || fail "a type error was accepted" ""
[[ "$plain" == "$WORK/semantic.elisa:2:2-7: variable \"count\" expects i64, got static u8&" ]] \
    || fail "the default format changed" "$plain"

human="$(ELISA_DIAGNOSTIC_FORMAT=human check "$WORK/semantic.elisa")" || fail "a type error was accepted" ""
expected="$WORK/semantic.elisa:2:2-7: error: variable \"count\" expects i64, got static u8&
  2 | 	count: i64 = \"three\"
    | 	^^^^^"
[[ "$human" == "$expected" ]] || fail "unexpected semantic diagnostic" "$human"

parse="$(ELISA_DIAGNOSTIC_FORMAT=human check "$WORK/parse.elisa")" || fail "a parse error was accepted" ""
grep -Fqx "$WORK/parse.elisa:2:5: error: unexpected token INDENT at top level" <<<"$parse" \
    || fail "the parse error has no label" "$parse"
grep -Fqx '  2 |     0' <<<"$parse" || fail "the parse error has no source line" "$parse"

other="$(ELISA_DIAGNOSTIC_FORMAT=json check "$WORK/semantic.elisa")" || fail "a type error was accepted" ""
[[ "$other" == "$plain" ]] || fail "a format other than human changed the output" "$other"

echo "human diagnostic format smoke passed"
