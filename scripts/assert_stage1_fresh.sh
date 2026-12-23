#!/usr/bin/env bash
# Refuse a stage1 product whose recorded compiler inputs no longer match the source tree.
#
# scripts/elisac_stage1.sh already does this for every check that drives the compiler
# through the WRAPPER. Most parity checks invoke `bin/elisac-stage1` directly, so they used
# to measure whatever binary happened to be on disk: edit the compiler, forget to reseed,
# and the gate passes -- against the OLD product, proving nothing about the change under
# test. This is the same guard, callable from those checks.
#
#   bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1" || exit $?
#
# ELISA_ALLOW_STALE_STAGE1=1 opts out, for deliberately profiling or bisecting an older
# build. A missing binary is NOT this script's business: the caller's own availability guard
# reports that, with its own name in the message.
set -uo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="${1:-${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}}"

[ "${ELISA_ALLOW_STALE_STAGE1:-0}" = 1 ] && exit 0
[ -x "$BIN" ] || exit 0

# Test scripts often pass a local product relative to their working directory. Normalize it
# before deciding whether it belongs to this compiler tree; otherwise `bin/elisac-stage1`
# silently bypasses the freshness guard while the default absolute path is checked.
BIN="$(cd -- "$(dirname -- "$BIN")" 2>/dev/null && pwd)/$(basename -- "$BIN")"

# The parity gate checks its product once before the checks start and again when they end
# (test/parity/run_all.sh), and names it in ELISA_GATE_FRESH_STAGE1 as "PATH|REFERENCE", where
# REFERENCE is a file carrying the product's modification time at that first check. Inside
# the gate the product is therefore known fresh while it still has that time; the gate's
# closing check catches a source edited, or a product replaced, during the run.
if [[ -n "${ELISA_GATE_FRESH_STAGE1:-}" && "$BIN" == "${ELISA_GATE_FRESH_STAGE1%%|*}" ]]; then
    gate_reference="${ELISA_GATE_FRESH_STAGE1#*|}"
    if [[ -f "$gate_reference" && ! "$BIN" -nt "$gate_reference" && ! "$BIN" -ot "$gate_reference" ]]; then
        exit 0
    fi
fi

# A binary under bin/ is the PRODUCT of this tree. One elsewhere was named deliberately
# (a snapshot, a bisect build, another worktree) and is not this tree's to judge.
case "$BIN" in
    "$ROOT/bin/"*) ;;
    *) exit 0 ;;
esac

# The Stage1 manifest includes the selected LLVM toolchain. Resolve the same defaults used
# by builds before checking it; many parity scripts invoke this guard without sourcing the
# shared platform setup themselves.
. "$ROOT/scripts/platform.sh"
# The seed records the resolved clang in its seed_configuration. Resolve it exactly as
# elisac_stage1.sh does, or a check run with a bootstrap compiler in the environment
# (ELISACORE_BIN, which the parity gate always exports) reports every product stale.
if [[ -z "${ELISA_CLANG:-}" ]]; then
  _fresh_clang="${ELISA_LLVM_BIN_DIR:-$(dirname -- "${LLVM_CONFIG:-}")}/clang"
  [[ -x "$_fresh_clang" ]] || _fresh_clang="$(command -v clang || true)"
  [[ -x "$_fresh_clang" ]] && export ELISA_CLANG="$_fresh_clang"
fi

# A snapshot that install_stage1.sh published was verified then, and nothing in it changes until
# the next one replaces it. What can change is the LLVM beside it: any patch release of the
# series it was built with will do. This needs no Python, so neither does an installed compiler.
installed_llvm=""
[[ -f "$ROOT/SNAPSHOT" ]] && installed_llvm="$(sed -n 's/^llvm:[[:space:]]*//p' "$ROOT/SNAPSHOT")"
if [[ -n "$installed_llvm" ]]; then
  selected_llvm="$("$LLVM_CONFIG" --version 2>/dev/null)"
  [[ "$selected_llvm" == "$installed_llvm".* ]] && exit 0
  echo "installed Stage1 needs LLVM $installed_llvm, but $LLVM_CONFIG is LLVM ${selected_llvm:-(it does not run)}; set LLVM_CONFIG to an LLVM $installed_llvm llvm-config" >&2
  exit 2
fi

if ! command -v "$ELISA_TOOL_PYTHON" >/dev/null 2>&1; then
  echo "cannot verify stage1 source provenance: $ELISA_TOOL_PYTHON is unavailable" >&2
  exit 2
fi
elisa_stage1_provenance check "$ROOT" "$BIN"
provenance_status=$?
if [[ "$provenance_status" -ne 0 ]]; then
  echo "run: $ROOT/scripts/elisac_stage1.sh --seed" >&2
  echo "set ELISA_ALLOW_STALE_STAGE1=1 only when intentionally testing an older product" >&2
  exit "$provenance_status"
fi
exit 0
