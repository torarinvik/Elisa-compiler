#!/usr/bin/env bash
# Refuse a stage0 ORACLE binary older than the Go sources it claims to have been built from.
#
# stage0 is what every parity check compares against. Edit it, forget `go build`, and the
# checks keep answering from the previous oracle -- a green suite that proves nothing about
# the change, and worse than the stage1 version of this mistake because the oracle defines
# what "correct" means here.
#
#   bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
#
# ELISA_ALLOW_STALE_STAGE0=1 opts out, for bisecting the oracle. A missing binary is the
# caller's own guard to report. A binary outside its source tree is not ours to judge unless
# it carries a receipt; then ELISA_STAGE0_SOURCE_ROOT must name the inputs to verify.
set -uo pipefail

BIN="${1:-${ELISACORE_BIN:-}}"
[ "${ELISA_ALLOW_STALE_STAGE0:-0}" = 1 ] && exit 0
[ -n "$BIN" ] || exit 0

# A verified Stage1 product can bootstrap the next Stage1 build when an older Go
# Stage0 does not understand language features used by the compiler sources. Its
# provenance manifest fingerprints the exact Elisa sources and build recipes, so
# validate it with the checker from the product's own checkout before accepting it.
if [ "${ELISA_STAGE1_SEED_BOOTSTRAP_KIND:-}" = stage1 ] || [ "$(basename "$BIN")" = "elisac-stage1" ]; then
    STAGE1_ROOT="$(cd "$(dirname "$BIN")/.." 2>/dev/null && pwd || true)"
    STAGE1_PROVENANCE="${STAGE1_ROOT:+$STAGE1_ROOT/scripts/stage1_provenance.py}"
    if [ -z "$STAGE1_ROOT" ] || [ ! -f "$STAGE1_PROVENANCE" ]; then
        echo "cannot verify Stage1 bootstrap provenance for $BIN" >&2
        exit 2
    fi
    . "$STAGE1_ROOT/scripts/platform.sh"
    provenance_python="${ELISA_TOOL_PYTHON:-python3}"
    if ! command -v "$provenance_python" >/dev/null 2>&1; then
        echo "cannot verify Stage1 bootstrap provenance: $provenance_python is unavailable (binary: $BIN)" >&2
        exit 2
    fi
    # Check the Stage1 product's recorded bootstrap inputs, not the compiler currently
    # selected to build the next product. In a Stage1-seeded build ELISACORE_BIN points
    # at this very bootstrap, which would otherwise be mistaken for the configuration
    # that originally produced it and make a valid cross-worktree Stage1 look stale.
    env -u ELISA_STAGE1_SEED_BOOTSTRAP_BIN \
        -u ELISA_STAGE1_SEED_STAGE0_BIN \
        -u BOOTSTRAP_BIN \
        -u STAGE0_BIN \
        -u ELISACORE_BIN \
        ELISA_PROVENANCE_LIBRARY_PATH_SET="${LIBRARY_PATH+x}" \
        ELISA_PROVENANCE_LIBRARY_PATH_VALUE="${LIBRARY_PATH-}" \
        ELISA_PROVENANCE_SDKROOT_SET="${SDKROOT+x}" \
        ELISA_PROVENANCE_SDKROOT_VALUE="${SDKROOT-}" \
        "$provenance_python" "$STAGE1_PROVENANCE" check "$STAGE1_ROOT" "$BIN" || {
        echo "Stage1 bootstrap product is stale or unverifiable: $BIN" >&2
        exit 2
    }
    exit 0
fi

# ELISACORE_BIN may be the oracle MEMO (tools/s0cache), which keys on the real binary's
# content hash and so is never itself stale -- check what it wraps.
case "$(basename "$BIN")" in
    s0cache) BIN="${ELISA_S0_REAL:-}"; [ -n "$BIN" ] || exit 0 ;;
esac
[ -x "$BIN" ] || exit 0

# The parity gate checks its Stage0 once before the checks start and again when they end
# (test/parity/run_all.sh), and names it in ELISA_GATE_FRESH_STAGE0 as "PATH|REFERENCE", where
# REFERENCE is a file carrying the binary's modification time at that first check. Inside the
# gate that binary is known fresh while it keeps that time; the gate's closing check catches a
# source edited, or a binary replaced, during the run.
if [[ -n "${ELISA_GATE_FRESH_STAGE0:-}" && "$BIN" == "${ELISA_GATE_FRESH_STAGE0%%|*}" ]]; then
    gate_reference="${ELISA_GATE_FRESH_STAGE0#*|}"
    if [[ -f "$gate_reference" && ! "$BIN" -nt "$gate_reference" && ! "$BIN" -ot "$gate_reference" ]]; then
        exit 0
    fi
fi
PROVENANCE="${BIN}.provenance.json"

if [ -n "${ELISA_STAGE0_SOURCE_ROOT:-}" ]; then
    STAGE0_ROOT="$(cd -- "$ELISA_STAGE0_SOURCE_ROOT" 2>/dev/null && pwd || true)"
    if [ -z "$STAGE0_ROOT" ] || [ ! -d "$STAGE0_ROOT/src" ]; then
        echo "cannot verify Stage0 source root: $ELISA_STAGE0_SOURCE_ROOT" >&2
        exit 2
    fi
else
    STAGE0_ROOT="$(cd -- "$(dirname -- "$BIN")/.." 2>/dev/null && pwd || true)"
    if [ -z "$STAGE0_ROOT" ] || [ ! -d "$STAGE0_ROOT/src" ]; then
        if [ -f "$PROVENANCE" ]; then
            echo "Stage0 provenance receipt exists without an adjacent source tree; set ELISA_STAGE0_SOURCE_ROOT to verify $BIN" >&2
            exit 2
        fi
        exit 0
    fi
fi
SRC="$STAGE0_ROOT/src"

print_stage0_rebuild_command() {
    printf 'run: python3 %q build --root %q --binary %q\n' \
        "$STAGE0_ROOT/scripts/stage0_provenance.py" "$STAGE0_ROOT" "$BIN" >&2
}

# Go-core's normal build recipe disables embedded VCS metadata. When its producer writes
# a content-bound receipt beside the binary, verify that receipt against both the binary
# bytes and the source/module inputs. Legacy VCS-stamped products continue through the
# revision check below until every producer has adopted receipt generation.
if [ -f "$PROVENANCE" ]; then
    if ! command -v python3 >/dev/null 2>&1; then
        echo "cannot verify Stage0 provenance: python3 is unavailable (binary: $BIN)" >&2
        exit 2
    fi
    PROVENANCE_CHECKER="$STAGE0_ROOT/scripts/stage0_provenance.py"
    if ! python3 - "$PROVENANCE" "$PROVENANCE_CHECKER" "$STAGE0_ROOT" "$BIN" <<'PY'
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys

receipt_path, checker_path, source_root, binary = sys.argv[1:]
try:
    receipt = json.loads(Path(receipt_path).read_text(encoding="utf-8"))
    spec = importlib.util.spec_from_file_location("stage0_provenance_checker", checker_path)
    if spec is None or spec.loader is None:
        raise RuntimeError("cannot load Stage0 provenance checker")
    checker = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(checker)
    if not isinstance(receipt, dict) or receipt.get("schema") != checker.SCHEMA:
        raise RuntimeError("Stage0 provenance receipt has an unsupported schema")
    context = receipt.get("build_context")
    if not isinstance(context, dict):
        raise RuntimeError("Stage0 provenance receipt has no build context")

    environment = os.environ.copy()
    replay_keys = (
        "GOOS", "GOARCH", "CGO_ENABLED", "GOEXPERIMENT", "GOAMD64", "GOARM",
        "GO386", "GOMIPS", "GOMIPS64", "GOPPC64", "GORISCV64", "GOWASM",
        "CGO_CFLAGS", "CGO_CPPFLAGS", "CGO_CXXFLAGS", "CGO_FFLAGS", "CGO_LDFLAGS",
    )
    for key in replay_keys:
        value = context.get(key)
        if not isinstance(value, str):
            raise RuntimeError(f"Stage0 provenance build context is missing {key}")
        if key.startswith("CGO_") and key in environment:
            continue
        environment[key] = value
    # Replay source-selection settings and Make-synthesized CGO flags only. Keep GOENV and
    # executable/toolchain selectors tied to the current process. Build-vcs and workspace
    # overrides are rejected by the producer; normalize them so source enumeration cannot
    # depend on unsupported GOFLAGS or workspace settings.
    environment["GOFLAGS"] = ""
    environment["GOWORK"] = "off"
    result = subprocess.run(
        [sys.executable, checker_path, "check", "--root", source_root, "--binary", binary],
        check=False,
        env=environment,
    )
    raise SystemExit(result.returncode)
except (OSError, ValueError, TypeError, json.JSONDecodeError, RuntimeError) as error:
    print(f"cannot prepare Stage0 provenance check: {error}", file=sys.stderr)
    raise SystemExit(2) from error
PY
    then
        echo "Stage0 oracle binary is stale or unverifiable: $BIN" >&2
        exit 2
    fi
    exit 0
fi

# Timestamps alone miss a stale product after switching branches or restoring a checkout:
# the current files can all be older than a binary built from a different revision. Go embeds
# its VCS revision in ordinary `go build` products; require that identity to match this source
# checkout and refuse products built from a dirty tree, whose exact input cannot be recovered
# from the binary. This check is only for a product that sits beside its own source tree.
REPO="$(git -C "$SRC" rev-parse --show-toplevel 2>/dev/null || true)"
if [ -n "$REPO" ]; then
    if ! command -v go >/dev/null 2>&1; then
        echo "cannot verify stage0 build revision: Go is unavailable (binary: $BIN)" >&2
        exit 2
    fi
    BUILD_INFO="$(go version -m "$BIN" 2>/dev/null || true)"
    BUILT_REVISION="$(printf '%s\n' "$BUILD_INFO" | awk '$1 == "build" && $2 ~ /^vcs[.]revision=/ { sub(/^vcs[.]revision=/, "", $2); print $2; exit }')"
    BUILT_MODIFIED="$(printf '%s\n' "$BUILD_INFO" | awk '$1 == "build" && $2 ~ /^vcs[.]modified=/ { sub(/^vcs[.]modified=/, "", $2); print $2; exit }')"
    CURRENT_REVISION="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || true)"
    if [ -z "$BUILT_REVISION" ] || [ -z "$CURRENT_REVISION" ]; then
        echo "cannot verify stage0 build revision for $BIN; rebuild with Go VCS build information" >&2
        exit 2
    fi
    if [ "$BUILT_REVISION" != "$CURRENT_REVISION" ] || [ "$BUILT_MODIFIED" != false ]; then
        echo "stage0 oracle binary has different source provenance: built revision ${BUILT_REVISION:-unknown} (modified=${BUILT_MODIFIED:-unknown}), current revision $CURRENT_REVISION" >&2
        print_stage0_rebuild_command
        echo "set ELISA_ALLOW_STALE_STAGE0=1 only when intentionally testing an older oracle" >&2
        exit 2
    fi
    DIRTY_SOURCE="$(git -C "$REPO" status --porcelain --untracked-files=all -- compiler/src compiler/go.mod compiler/go.sum 2>/dev/null || true)"
    if [ -n "$DIRTY_SOURCE" ]; then
        echo "stage0 source tree has uncommitted changes; rebuild after committing or explicitly allow the stale oracle" >&2
        exit 2
    fi
fi

newer="$(find "$SRC" -name '*.go' -newer "$BIN" -print -quit 2>/dev/null)"
[ -n "$newer" ] || exit 0

echo "stage0 oracle binary is stale: $newer is newer than $BIN" >&2
print_stage0_rebuild_command
echo "set ELISA_ALLOW_STALE_STAGE0=1 only when intentionally testing an older oracle" >&2
exit 2
