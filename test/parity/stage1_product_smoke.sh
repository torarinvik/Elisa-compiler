#!/usr/bin/env bash
# gate-reporter: none
. "$(dirname "${BASH_SOURCE[0]}")/../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Standing product gate: stage1 product binary compiles a fixed fixture to a
# native object that links and runs with exit 42 — without invoking stage0.
#
# Seed (once, allowed): scripts/elisac_stage1.sh --seed
# After seed, this smoke unsets ELISACORE_BIN and refuses a Go bootstrap path.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRATCH_DIR="${STAGE1_PRODUCT_SCRATCH:-$ROOT/build/stage1_product_smoke}"
mkdir -p "$SCRATCH_DIR"
BIN="${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}"
bash "$ROOT/scripts/assert_stage1_fresh.sh" "$BIN" || exit $?
WRAPPER="$ROOT/scripts/elisac_stage1.sh"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"

if [[ ! -x "$BIN" ]]; then
  echo "stage1_product_smoke FAIL: missing product binary $BIN (run scripts/elisac_stage1.sh --seed once)" >&2
  exit 1
fi
if [[ ! -x "$WRAPPER" ]]; then
  echo "stage1_product_smoke FAIL: missing $WRAPPER" >&2
  exit 1
fi
if [[ ! -f "$RUNTIME" ]]; then
  echo "stage1_product_smoke FAIL: missing runtime object $RUNTIME" >&2
  exit 1
fi

# Isolate from stage0: no ELISACORE_BIN, no ~/.elisac on PATH for the compile step.
unset ELISACORE_BIN || true
export ELISACORE_RETAINED_SERVER=
export ELISA_STAGE1_BIN="$BIN"
export PATH="${ELISA_TOOL_SHIM_DIR:+$ELISA_TOOL_SHIM_DIR:}/usr/bin:/bin:${ELISA_BREW_BIN:+$ELISA_BREW_BIN:}$ELISA_LLVM_BIN_DIR${ELISA_LLVM_BIN_DIR:+:$ELISA_LLVM_BIN_DIR}"

fixture="$SCRATCH_DIR/fixture.elisa"
obj="$SCRATCH_DIR/fixture.o"
prog="$SCRATCH_DIR/fixture_prog"
cat >"$fixture" <<'EOF'
def main() -> i64:
    return 42
EOF

bash "$WRAPPER" -o "$obj" "$fixture"
[[ -f "$obj" && -s "$obj" ]] || { echo "stage1_product_smoke FAIL: no object"; exit 1; }

# The complete runtime object intentionally contains platform callback/varargs
# bridges whose foreign implementations are only needed by programs that use
# those APIs. Dead-strip unused runtime sections so a scalar fixture does not
# require every optional host bridge at link time.
clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$prog" "$obj" "$RUNTIME"
got="$("$prog"; echo $?)"
# prog exit is in $?, capture carefully
set +e
"$prog"
got=$?
set -e
if [[ "$got" -ne 42 ]]; then
  echo "stage1_product_smoke FAIL: exit $got want 42" >&2
  exit 1
fi

# Prove we did not invoke stage0 Go elisac during the compile: product binary path.
if ! file "$BIN" | grep  'Mach-O\|ELF' >/dev/null; then
  echo "stage1_product_smoke FAIL: product binary not a native executable" >&2
  exit 1
fi

echo "stage1_product_smoke OK: product $BIN compiled fixture → exit 42 (no stage0)"

"$ELISA_TOOL_PYTHON" "$ROOT/test/parity/semantic_analysis/compiler_atom_checks/stage1_region_constant_smoke.py" "$BIN"

# Exercise program-lived arenas in linked Stage1 output. The first case covers
# a global-region selector passed to a region-parameterized function; the second
# covers `in source`, a pinned local container and `new[source]` at runtime.
for region_fixture in region_only_specialization global_region_native; do
  region_source="$ROOT/test/fixtures/self_parse_syntax/$region_fixture.elisa"
  region_obj="$SCRATCH_DIR/$region_fixture.o"
  region_prog="$SCRATCH_DIR/$region_fixture"
  bash "$WRAPPER" -o "$region_obj" "$region_source"
  [[ -s "$region_obj" ]] || { echo "stage1_product_smoke FAIL: no object for $region_fixture"; exit 1; }
  clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$region_prog" "$region_obj" "$RUNTIME"
  set +e
  "$region_prog"
  region_status=$?
  set -e
  if [[ "$region_status" -ne 0 ]]; then
    echo "stage1_product_smoke FAIL: $region_fixture exited $region_status (want 0)" >&2
    exit 1
  fi
  echo "stage1_product_smoke OK: $region_fixture linked and ran (no stage0)"
done

# The installed snapshot has no .git directory. Exercise its public wrapper so
# startup cannot accidentally depend on running from the compiler checkout.
snapshot_prefix="$SCRATCH_DIR/snapshot-prefix"
snapshot_obj="$SCRATCH_DIR/snapshot-fixture.o"
ELISAC_PREFIX="$snapshot_prefix" bash "$ROOT/scripts/install_stage1.sh"
unset ELISACORE_BIN ELISA_STAGE1_BIN ELISA_STAGE1_ROOT ELISA_STAGE1_SELF
unset ELISA_RUNTIME_OBJ ELISA_LLVM_BIN_DIR ELISA_CLANG
"$snapshot_prefix/elisac-stage1" -o "$snapshot_obj" "$fixture"
[[ -s "$snapshot_obj" ]] || { echo "stage1_product_smoke FAIL: installed snapshot did not emit an object" >&2; exit 1; }
echo "stage1_product_smoke OK: installed snapshot wrapper compiled fixture (no .git)"
