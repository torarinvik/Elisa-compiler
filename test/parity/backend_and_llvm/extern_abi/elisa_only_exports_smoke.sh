#!/usr/bin/env bash
# Exports that pass a protocol's package, which only another object of Elisa can call. The object
# shows nothing beside them, so two objects can include one library; the header leaves them out;
# and an export that passes another package than its target, or hides an error of it, is refused.
#
# Usage: test/parity/backend_and_llvm/export_abi/elisa_only_exports_smoke.sh
#   ELISA_STAGE1_BIN overrides the compiler.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/scripts/platform.sh"
STAGE1="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
FIXTURES="$ROOT/test/fixtures/backend/elisa_exports"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
NM="$ELISA_LLVM_BIN_DIR/llvm-nm"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$STAGE1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/elisa-only-exports.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "elisa only exports smoke: $1" >&2; exit 1; }

for level in O0 O2; do
  for unit in provider client; do
    "$STAGE1" -emit obj "-$level" -o "$WORK/$unit-$level.o" "$FIXTURES/$unit.elisa" >"$WORK/out.txt" 2>&1 || {
      cat "$WORK/out.txt" >&2
      fail "no $unit at $level"
    }
  done
done
for provider in O0 O2; do
  for client in O0 O2; do
    clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$WORK/program" "$WORK/provider-$provider.o" "$WORK/client-$client.o" "$RUNTIME"
    status=0
    "$WORK/program" || status=$?
    [[ "$status" -eq 0 ]] || fail "call $status answers wrong, provider at $provider and client at $client"
  done
done

# What the object shows is what it exports.
sed -n 's/^export fn \([a-z_]*\)(.*/\1/p' "$FIXTURES/provider.elisa" | sort >"$WORK/exported.txt"
"$NM" --defined-only --extern-only --format=just-symbols "$WORK/provider-O2.o" | sed 's/^_//' | sort >"$WORK/shown.txt"
diff "$WORK/exported.txt" "$WORK/shown.txt" >&2 || fail "the object shows something else than its exports"

# The header names each function that it leaves out, and C compiles it.
"$STAGE1" -emit header -o "$WORK/provider.h" "$FIXTURES/provider.elisa"
[[ "$(grep -c "^// [a-z_]* is left out: it passes a protocol's package, which only Elisa can\.$" "$WORK/provider.h")" -eq 12 ]] || fail "the header does not name what it leaves out"
grep -Fxq 'int64_t twice(int64_t arg0);' "$WORK/provider.h" || fail "the header lacks a function that C can call"
grep -Fxq 'int64_t number_of(const Named *arg0);' "$WORK/provider.h" || fail "the header lacks a function that takes a reference"
! grep -q '^struct Named' "$WORK/provider.h" || fail "the header lays out a struct that holds a package"
clang -std=c11 -Wall -Werror -fsyntax-only -x c "$WORK/provider.h"
clang -Wall -Werror -fsyntax-only -x c++ "$WORK/provider.h"

refused() { # MESSAGE, with the program on standard input
  { printf 'include "%s"\n' "$FIXTURES/pushes.elisa"; cat; } >"$WORK/refused.elisa"
  ! "$STAGE1" -emit check "$WORK/refused.elisa" >"$WORK/out.txt" 2>&1 || fail "accepted, though $1"
  grep -Fq "$1" "$WORK/out.txt" || { cat "$WORK/out.txt" >&2; fail "refused for another reason than: $1"; }
}
refused 'export func "stored" and its target "Pushes::items" differ in the type of parameter 1' <<'ELISA'
export fn stored(store: dyn Store[u8], count: i64) -> i64 = Pushes::items
ELISA
refused 'export func "owning" and its target "Pushes::once" differ in the type of parameter 1' <<'ELISA'
export fn owning(push: owned dyn Push, value: i64) -> i64 = Pushes::once
ELISA
refused 'export func "one" and its target "Pushes::all_of" differ in the type of parameter 1' <<'ELISA'
export fn one(pushes: dyn Push, value: i64) -> i64 = Pushes::all_of
ELISA
refused 'export func "hiding" must declare the errors that its target "Pushes::found" may raise' <<'ELISA'
export fn hiding(push: dyn Push, value: i64) -> i64 = Pushes::found
ELISA
refused 'export func "warning" declares errors that its target "Pushes::once" does not raise' <<'ELISA'
export fn warning(push: dyn Push, value: i64) -> i64 error[Missing] = Pushes::once
ELISA
echo 'elisa only exports smoke OK'
