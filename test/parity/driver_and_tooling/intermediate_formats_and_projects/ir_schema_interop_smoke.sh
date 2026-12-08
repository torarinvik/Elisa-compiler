#!/bin/bash
# Two independent readings of the same `.elisair` must agree.
#
# This is the claim the v2 schema exists to support. stage0 writes the bundle
# from its Go AST; the reader under test is written in Elisa (src/driver/
# frontend_ir.elisa) and has no access to stage0's types — only to the type table
# the file carries and the length prefix on every field. If the format really is
# language-neutral, the two must report the same structure for every bundle.
#
# The v1 gob format could not be checked this way at all: its payload WAS Go's
# type graph, so there was no second implementation to disagree with.
#
# Each side prints one line:
#   ok 2 types=<n> nodes=<n> root=<n> source=<name>
#
# gate-shards: 8 — the gate runs this sweep as 8 checks of an eighth of the programs each
# (gate_shard.sh in test/parity/shared/gate_runner). The few programs that include the
# compiler's own sources are far slower to compile than the rest, and the round-robin split
# spreads them over the shards.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
# Resolve the stage0 compiler the same way every other check does. This hardcoded a
# stage0 path and honoured neither ELISACORE_BIN nor the CORE selected just above,
# so in any worktree whose stage0 lives elsewhere the check failed instantly with
# "No such file or directory" — a configuration miss wearing the costume of a real failure.
EC="${ELISAC:-${ELISACORE_BIN:-$CORE/compiler/bin/elisac}}"
source "$ROOT/test/parity/shared/gate_runner/gate_shard.sh"
gate_shard_parse
# Shards run at the same time, so each builds its readers and writes its bundles in a
# directory of its own.
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/ir_interop.XXXXXX")"
trap 'rm -rf "$BUILD"' EXIT INT TERM HUP

if [[ ! -d "$CORE/compiler/src/frontendir" ]]; then
    echo "FAIL: stage0 checkout not found at $CORE (set ELISA_CORE)" >&2
    exit 1
fi

# Build the Elisa-side reader probe. It includes the std, so the runtime is
# already in the object — linking elisacore_runtime.o as well is a duplicate
# symbol error, not a missing one.
if ! "$EC" -emit obj -o "$BUILD/probe.o" "$ROOT/test/parity/driver_and_tooling/intermediate_formats_and_projects/ir_reader_probe.elisa" 2>"$BUILD/compile.log"; then
    echo "FAIL: could not compile the Elisa reader probe"
    grep -v "warning:" "$BUILD/compile.log" | head -10
    exit 1
fi
# The OPTIONAL hooks a real link resolves to the compiler's weak fallbacks.
# Without them this link fails outright on _elisa_profile_* (the arena calls
# the profiler ABI unconditionally), which is what kept this gate red.
source "$ROOT/test/parity/shared/native_optional_hook_objects.sh"
elisa_native_optional_hook_objects "$BUILD" "$ROOT"
if ! clang -o "$BUILD/probe" "$BUILD/probe.o" "${ELISA_OPTIONAL_HOOK_OBJECTS[@]}" 2>"$BUILD/link.log"; then
    echo "FAIL: could not link the Elisa reader probe"
    head -10 "$BUILD/link.log"
    exit 1
fi

# Build the Go-side reader once. `go run` per bundle dominated the runtime of
# this check (a compile per case, hundreds of cases) for no benefit.
if ! (cd "$CORE/compiler" && go build -o "$BUILD/stat" ./src/frontendir/stat) 2>"$BUILD/gobuild.log"; then
    echo "FAIL: could not build the stage0 bundle reader"
    head -10 "$BUILD/gobuild.log"
    exit 1
fi

pass=0
fail=0
skip=0

check_one() {
    local source="$1"
    local bundle="$BUILD/case.elisair"
    if ! "$EC" -emit ir -o "$bundle" "$source" >/dev/null 2>&1; then
        skip=$((skip + 1))
        return
    fi
    local from_go from_elisa
    from_go="$("$BUILD/stat" "$bundle" 2>&1)"
    from_elisa="$("$BUILD/probe" "$bundle" 2>&1)"
    if [[ "$from_go" == "$from_elisa" && "$from_elisa" == ok* ]]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        echo "DISAGREE $source"
        echo "  stage0 (Go):    $from_go"
        echo "  stage1 (Elisa): $from_elisa"
    fi
}

while IFS= read -r -d '' source; do
    check_one "$source"
done < <(find "$ROOT/test/repro" "$ROOT/test/fixtures" -name "*.elisa" -print0 2>/dev/null |
    LC_ALL=C sort -z | gate_shard_paths)

echo "ir schema interop: shard $GATE_SHARD_NUMBER/$GATE_SHARD_COUNT pass=$pass fail=$fail skipped=$skip"
(( fail == 0 )) || exit 1
# The whole sweep must read at least one bundle. A single shard may hold only programs that
# Stage0 rejects, which proves nothing either way.
if gate_shard_is_whole && (( pass == 0 )); then
    exit 1
fi
exit 0
