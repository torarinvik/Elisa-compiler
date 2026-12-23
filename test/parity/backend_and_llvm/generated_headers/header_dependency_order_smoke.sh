#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE0="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
bash "$ROOT/scripts/assert_stage0_fresh.sh" "$STAGE0" || exit $?
STAGE1="$ROOT/scripts/elisac_stage1.sh"
FIXTURE="$ROOT/test/repro/foreign_interfaces/exports_headers_and_linking/header_dependency_order.elisa"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

"$STAGE0" -emit header -o "$WORK/stage0.h" "$FIXTURE"
"$STAGE1" -emit header -o "$WORK/stage1.h" "$FIXTURE"
cmp "$WORK/stage0.h" "$WORK/stage1.h"

echo "header dependency-order parity OK"
