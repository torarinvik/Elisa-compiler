#!/usr/bin/env bash
# Run the compiler's resumable handlers against the Lean model: ResumableCases.lean derives,
# from Resumption.lean's `cancel`, the destructor order of a computation cancelled at each
# of its suspension points, for several depths, and the compiled program must reproduce it
# exactly at -O0 and -O2. Stage1 only: Stage0 has no resumable handlers.
set -euo pipefail
cd "$(dirname "$0")"
root="$(cd ../.. && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
lean -o "$work/Resumption.olean" Resumption.lean
export LEAN_PATH="$work${LEAN_PATH:+:$LEAN_PATH}"
{
    cat resumable_effect_checks.elisa
    echo
    lean --run ResumableCases.lean
} > "$work/check.elisa"
compiler="${ELISA_STAGE1_BIN:-$root/bin/elisac-stage1}"
cases="$(grep -c 'if not (check(' "$work/check.elisa")"
for level in -O0 -O2; do
    "$compiler" "$level" -emit exe -o "$work/check" "$work/check.elisa"
    status=0
    "$work/check" || status=$?
    [[ $status == 0 ]] || { echo "resumable correspondence $level: case $status differs from the model" >&2; exit 1; }
done
echo "resumable correspondence OK: $cases cancellation points agree with the model at -O0 and -O2"
