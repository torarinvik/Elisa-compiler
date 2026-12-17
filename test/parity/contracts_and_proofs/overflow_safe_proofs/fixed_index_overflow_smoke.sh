#!/usr/bin/env bash
# Strict fixed-index reasoning must reject arithmetic it cannot represent and empty slices.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
WRAPPER="$REPO_ROOT/scripts/elisac_stage1.sh"
SOURCE="$REPO_ROOT/test/parity/fixtures/proof_arithmetic/fixed_index_overflow.elisa"

output="$("$WRAPPER" -emit interpret "$SOURCE" 2>&1)"
count="$(printf '%s\n' "$output" | grep -c 'unchecked index requires')"

if [[ "$count" -ne 2 ]]; then
    printf 'fixed-index overflow regression: expected 2 strict diagnostics, got %s\n%s\n' "$count" "$output" >&2
    exit 1
fi

# Fixed parameter and member slices have the same limits as local arrays.
slices="$REPO_ROOT/test/parity/fixtures/proof_arithmetic/fixed_slice_bounds.elisa"
if output="$("$WRAPPER" -emit interpret "$slices" 2>&1)"; then
    echo "accepted invalid fixed array slices" >&2
    exit 1
fi
for message in 'constant slice end 10 out of bounds' 'constant slice end 9 out of bounds' 'constant slice start 5 is after end 2' 'start = 6: span.len is 2' 'start = 6: part.len is 2'; do
    if ! grep -Fq "$message" <<< "$output"; then
        printf 'missing %s\n%s\n' "$message" "$output" >&2
        exit 1
    fi
done

echo "fixed-index smoke OK: arithmetic overflow, empty views and invalid fixed slices rejected"
