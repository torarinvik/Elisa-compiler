#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"

# The provenance unit suite mocks `go build` and `go version -m`, so this gate
# exercises receipt creation and freshness checks without rebuilding Stage0. GOFLAGS is part of
# a receipt, so a value that this machine sets would end up in the ones compared here.
env -u GOFLAGS python3 -B "$REPO_ROOT/scripts/stage1_build_support/test_stage0_provenance.py"
printf 'stage0 provenance smoke OK\n'
