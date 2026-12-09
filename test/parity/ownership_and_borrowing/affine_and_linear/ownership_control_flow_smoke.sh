#!/usr/bin/env bash
# Builds and runs the ownership probes, which include the compiler's own semantic sources.
#
# Every probe includes the same semantic module, and analysing that module is nearly all of a
# probe's build. So the probes are built as ONE program: each probe's `main` becomes a function
# named after the probe, and a generated `main` calls them all in turn and names each that
# returns a nonzero status. Probes named on the command line are the ones combined.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
PROBES="$ROOT/test/repro/ownership_and_borrowing/control_flow_ownership"
source "$ROOT/test/parity/shared/run_timeout.sh"
if [[ $# -eq 0 ]]; then
    set -- ownership_control_flow_probe ownership_dead_paths_probe ownership_while_paths_probe \
        ownership_for_paths_probe protocol_transition_eligibility_probe protocol_module_authority_probe \
        derived_rule_identity_probe derived_snapshot_predicate_probe
fi
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-owner-cfg.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# Each probe must include exactly the semantic module and nothing else, so that combining them
# changes no probe's view of the compiler.
combined="$WORK/combined.elisa"
{
    printf 'include "%s/src/semantic/semantic.elisa"\n' "$ROOT"
    printf 'extern printf(format: cstr, ...) -> i32 can[Console, Unsafe.RawExtern]\n\n'
    for probe in "$@"; do
        source_file="$PROBES/$probe.elisa"
        [[ -f "$source_file" ]] || { echo "ownership control flow: no probe $probe" >&2; exit 2; }
        includes="$(grep -c '^include ' "$source_file")"
        if [[ "$includes" != 1 ]] || ! grep -qx 'include "../../../../src/semantic/semantic.elisa"' "$source_file"; then
            echo "ownership control flow: $probe must include only src/semantic/semantic.elisa" >&2
            exit 2
        fi
        grep -v '^include ' "$source_file" | sed "s/^def main()/def ${probe}()/"
        printf '\n'
    done
    printf 'def main() -> i32 can[Memory.Allocate, Abort.Panic, Console, Unsafe.RawExtern]:\n'
    printf '    failures: mutable i32 = 0\n'
    for probe in "$@"; do
        printf '    %s_status: i32 = %s()\n' "$probe" "$probe"
        printf '    if %s_status != 0:\n' "$probe"
        printf '        printf("%s failed with status %%d\\n", %s_status)\n' "$probe" "$probe"
        printf '        failures <- failures + 1\n'
    done
    printf '    failures\n'
} > "$combined"

elisa_run_timeout 300 env -u ELISACORE_BIN -u ELISA_CORE ELISA_STAGE1_BIN="$STAGE1" \
    bash "$ROOT/scripts/elisac_stage1.sh" -emit exe -O0 -permissive \
    -o "$WORK/probes" "$combined" >"$WORK/build.log" 2>&1 || {
    tail -100 "$WORK/build.log" >&2
    exit 1
}
status=0
elisa_run_timeout 60 "$WORK/probes" || status=$?
if [[ "$status" -ne 0 ]]; then
    echo "ownership control flow FAILED: $status probe(s) returned a nonzero status" >&2
    exit 1
fi
echo "Ownership CFG observations pass: $*"
