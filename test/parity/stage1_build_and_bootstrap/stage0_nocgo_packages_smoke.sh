#!/usr/bin/env bash
# Pure-Go analysis and the LLVM-unavailable backend stub must compile without cgo.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
# The Stage0 tree is ELISA_CORE, else the checkout that holds ELISACORE_BIN
# (<core>/compiler/bin/elisac), else the Elisa-core checkout beside this repository.
if [[ -z "${ELISA_CORE:-}" && -n "${ELISACORE_BIN:-}" && -x "$ELISACORE_BIN" ]]; then
    ELISA_CORE="$(cd -- "$(dirname -- "$ELISACORE_BIN")/../.." && pwd)"
fi
CORE="${ELISA_CORE:-$ROOT/../../Go projects/Elisa-core}"
cd "$CORE/compiler"
CGO_ENABLED=0 go build ./src/semantic ./src/backend
CGO_ENABLED=0 go test ./src/backendstubcheck -count=1
echo "Stage0 analysis and backend stub build without cgo"
