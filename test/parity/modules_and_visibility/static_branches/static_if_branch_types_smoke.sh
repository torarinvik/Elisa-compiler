#!/usr/bin/env bash
# Only the taken `static if` branch's declarations exist: the fixture declares each struct,
# enum, payload enum, type alias and const once per platform branch, and each probe returns a size or
# ordinal that tells the branches apart. Compile it for macOS and for Windows and check
# that every probe reports the layout of the branch that target takes.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
SOURCE="$ROOT/test/repro/modules_and_visibility/static_if_and_blocks/static_if_branch_types.elisa"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-static-if-branch-types.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

# probe=expected value, per target.
MACOS="probe_top_watch_size=8 probe_top_length_size=2 probe_top_readable=1 probe_poll_entry_size=8 probe_wide_ordinal=1 probe_shape_size=16 probe_handle_size=4 probe_events=3 probe_chain_size=4 probe_entry_size=8 probe_length_size=2 probe_readable=1 probe_width_size=2"
WINDOWS="probe_top_watch_size=16 probe_top_length_size=8 probe_top_readable=256 probe_poll_entry_size=16 probe_wide_ordinal=0 probe_shape_size=32 probe_handle_size=8 probe_events=768 probe_chain_size=16 probe_entry_size=16 probe_length_size=8 probe_readable=256 probe_width_size=2"

check_target() {
    local triple="$1" expected="$2"
    "$STAGE1" -emit llvm -O2 -target-triple "$triple" -o "$WORK/$triple.ll" "$SOURCE" >/dev/null
    python3 - "$WORK/$triple.ll" "$triple" $expected <<'PY'
import re, sys
ir = open(sys.argv[1]).read()
triple = sys.argv[2]
failures = []
for pair in sys.argv[3:]:
    probe, expected = pair.split("=")
    # At -O2 each probe folds to `ret i64 N`.
    match = re.search(r"define [^@]*@" + probe + r"\(\)[^{]*\{\s*(?:\w+:\s*)?ret i64 (-?\d+)", ir)
    got = match.group(1) if match else "no constant"
    if got != expected:
        failures.append(f"{probe} returned {got}, expected {expected}")
if failures:
    sys.exit(f"static_if_branch_types_smoke FAIL for {triple}: " + "; ".join(failures))
PY
}

check_target aarch64-apple-darwin "$MACOS"
check_target x86_64-w64-windows-gnu "$WINDOWS"
echo 'static if branch types smoke OK'
