#!/usr/bin/env bash
# A module may declare a `load` that can fail beside the runtime's own `load[T]`. The runtime's
# calls of `load` mean the runtime's function; they were taken for the module's and declined.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-fallible-load.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

cat >"$WORK/load.elisa" <<'ELISA'
include "std:elisacore_runtime_concurrency.elisa"
include "std:elisacore_runtime_prelude.elisa"
include "std:collections.elisa"
include "std:elisacore_runtime_strings.elisa"

error Refused:
    Empty

struct Learner:
    count: mutable i32

module Files:
    public:
        def load(learner: mutable Learner&, path: view[u8]) -> void error[Refused]:
            raise Refused.Empty if path.len == 0
            learner.count <- 42

def loaded(length: usize) -> i32 can[Memory.Allocate, Abort.Panic]:
    learner: mutable Learner = Learner{count: 0}
    path: darray[u8] = [1, 2]
    catch Files::load(&learner, path[0:length]):
        _: learner.count
        error _: 1

def main() -> i32 can[Global{Read,Write}, Atomics.Load, Memory.Allocate, Abort.Panic]:
    cell = atomic_cell(3)
    loaded(2) + loaded(0) + atomic_load_acquire(&cell)
ELISA
"$STAGE1" -emit exe -o "$WORK/load" "$WORK/load.elisa"
answer=0
"$WORK/load" || answer=$?
[[ "$answer" == 46 ]] || { echo "runtime load beside a fallible load answered $answer, not 46" >&2; exit 1; }
echo "runtime template beside a fallible module function smoke OK"
