#!/usr/bin/env bash
# scripts/elisac_stage1.sh starts the compiler and never itself: ELISA_STAGE1_BIN may name an
# installed `elisac-stage1`, which is a script that starts this one, and a product that leads back
# to the launcher ends with a plain error.
#
# Usage: test/parity/stage1_build_and_bootstrap/launcher_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
. "$(dirname "${BASH_SOURCE[0]}")/../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-launcher.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failures=0
fail() { echo "FAIL $1" >&2; failures=$((failures + 1)); }
# A launcher that starts itself never ends: the limit covers it and all that it started.
limited() { "$ELISA_TOOL_PYTHON" "$ROOT/scripts/run_with_timeout.py" 60 -- "$@" >"$WORK/log" 2>&1; }

printf 'def main() -> i32:\n    0\n' >"$WORK/program.elisa"
for interpreter in '/bin/sh' '/usr/bin/env bash'; do
  printf '#!%s\nexec "%s/scripts/elisac_stage1.sh" "$@"\n' "$interpreter" "$ROOT" >"$WORK/installed"
  chmod +x "$WORK/installed"
  rm -f "$WORK/program.o"
  ELISA_STAGE1_BIN="$WORK/installed" limited "$WORK/installed" -emit obj -o "$WORK/program.o" "$WORK/program.elisa" \
    || fail "a wrapper for $interpreter: $(tail -1 "$WORK/log")"
  [[ -s "$WORK/program.o" ]] || fail "a wrapper for $interpreter: no object"
done

mkdir -p "$WORK/tree/bin"
ln -s "$ROOT/scripts" "$WORK/tree/scripts"
# `exec` makes the wrapper the launcher's own child, and without it a shell stands between them.
for start in 'exec ' ''; do
  printf '#!/bin/sh\n%s"%s/tree/scripts/elisac_stage1.sh" "$@"\n' "$start" "$WORK" >"$WORK/tree/bin/elisac-stage1"
  chmod +x "$WORK/tree/bin/elisac-stage1"
  status=0
  ELISA_STAGE1_BIN="" ELISA_ALLOW_STALE_STAGE1=1 limited "$WORK/tree/scripts/elisac_stage1.sh" -emit obj -o "$WORK/again.o" "$WORK/program.elisa" || status=$?
  [[ "$status" -eq 2 ]] || fail "a product that leads back to the launcher (${start:-no exec}): exit $status, not 2"
  grep -q 'set ELISA_STAGE1_BIN to the compiled product' "$WORK/log" || fail "a product that leads back to the launcher (${start:-no exec}): $(tail -1 "$WORK/log")"
done

[[ "$failures" -eq 0 ]] || { echo "launcher smoke: $failures failure(s)" >&2; exit 1; }
echo "launcher smoke OK: the launcher starts the compiler and never itself"
