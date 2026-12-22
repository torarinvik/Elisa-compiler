#!/usr/bin/env bash
# `export fn NAME(...) = Module::template[f32]` exports one instantiation of a template. The
# argument may be a scalar, and the template is the named module's even where others share its
# name. Scalars were declined, and the first template of the name was taken.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-generic-export.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

cat >"$WORK/totals.elisa" <<'ELISA'
module Decoy:
    public:
        def total[Value](values: view[Value]) -> f64:
            1000.0
module Sums:
    public:
        def total[Value](values: view[Value]) -> f64:
            (sum + value.f64() for value in values with sum: f64 = 0.0)
def total[Value](values: view[Value]) -> f64:
    2000.0
export fn total_f32(values: view[f32]) -> f64 = Sums::total[f32]
export fn total_f64(values: view[f64]) -> f64 = Sums::total[f64]
export fn decoy_f64(values: view[f64]) -> f64 = Decoy::total[f64]
export fn top_f64(values: view[f64]) -> f64 = total[f64]
ELISA
cat >"$WORK/caller.c" <<'C'
#include <stddef.h>
#include <stdio.h>
double total_f32(const float*,size_t),total_f64(const double*,size_t),decoy_f64(const double*,size_t),top_f64(const double*,size_t);
int main(void){float a[]={1.5f,2};double b[]={3,4.25};printf("%g %g %g %g\n",total_f32(a,2),total_f64(b,2),decoy_f64(b,2),top_f64(b,2));}
C
"$STAGE1" -emit obj -o "$WORK/totals.o" "$WORK/totals.elisa"
clang -w "$WORK/caller.c" "$WORK/totals.o" "${ELISA_RUNTIME_OBJ:-$ROOT/build/runtime/elisacore_runtime.o}" "$ROOT/test/parity/profile_hooks.c" -o "$WORK/caller"
answer="$("$WORK/caller")"
[[ "$answer" == "3.5 7.25 1000 2000" ]] || { echo "generic exports answered '$answer'" >&2; exit 1; }
echo "generic function exports smoke OK"
