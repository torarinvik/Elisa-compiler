#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Three modules each declare a type named `Inversion`: a const enum, a struct and a named
# tuple (test/differential/cases/type_name_resolution/same_short_type_names/). Each bare `Inversion` must mean its
# own module's type whichever module comes first, and every way of compiling the modules
# must agree. The differential cases run a CPU object of each order on both compilers; this
# smoke compiles the same modules, in both orders, into an NVIDIA kernel, a Metal kernel and
# a Python module, compiles the Metal source on the GPU where there is one, and runs the
# Python module where there is a Python to build it for. A field the struct lacks must still
# be refused, by both compilers in the same words.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
MODULES="$ROOT/test/differential/cases/type_name_resolution/same_short_type_names"
PYTHON_BIN="${PYTHON_BIN:-$ELISA_PYTHON314_BIN}"
PYTHON_CONFIG="${PYTHON_CONFIG:-$ELISA_PYTHON314_CONFIG}"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/same-short-type-names.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "same short type names smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

device_check=""
if command -v swiftc >/dev/null 2>&1 && swiftc -O -o "$WORK/device_check" "$ROOT/test/parity/webassembly_and_gpu/gpu_kernels/msl_device_check.swift" >"$WORK/swift.log" 2>&1; then
    device_check="$WORK/device_check"
fi
python_module=no
if [[ -x "$PYTHON_BIN" && -x "$PYTHON_CONFIG" && -x "$CLANG" && -f "$ROOT/build/runtime/elisacore_runtime.o" ]]; then
    python_module=yes
fi

# Include the modules in the order ORDER names them.
write_includes() {
    for module in $1; do
        echo "include \"$MODULES/$module.elisa\""
    done
}

for order_name in enum_first struct_first; do
    case "$order_name" in
        enum_first) order="outcomes settings shapes entry" ;;
        struct_first) order="settings shapes outcomes entry" ;;
    esac

    kernel_program="$WORK/$order_name.kernel.elisa"
    {
        write_includes "$order"
        cat <<'ELISA'
include "std:gpu.elisa"

@callconv(gpu_kernel)
def summarize_entry(values: mutable i32&, count: u32) -> void:
    index: u32 = Gpu::thread_in_grid()
    if index < count:
        values[index] <- Entry::summary(index % 2 == 0, index)

export fn summarize(values: mutable i32&, count: u32) -> void = summarize_entry
ELISA
    } >"$kernel_program"
    "$STAGE1" -O2 -foverflow=wrap -mcpu=sm_75 -emit ptx -o "$WORK/$order_name.ptx" "$kernel_program" >"$WORK/$order_name.ptx.log" 2>&1 || {
        cat "$WORK/$order_name.ptx.log" >&2
        fail "$order_name: -emit ptx refused the program"
    }
    grep -q '^\.visible \.entry summarize(' "$WORK/$order_name.ptx" || fail "$order_name: the PTX has no kernel entry"

    # -emit msl refuses a named tuple, so the Metal kernel reads the enum and the struct.
    metal_program="$WORK/$order_name.metal.elisa"
    {
        write_includes "$order"
        cat <<'ELISA'
include "std:gpu.elisa"

@callconv(gpu_kernel)
def read_entry(values: mutable i32&, count: u32) -> void:
    index: u32 = Gpu::thread_in_grid()
    if index < count:
        values[index] <- Entry::enum_reading(index % 2 == 0) * 100 + Entry::struct_reading(index)

export fn read(values: mutable i32&, count: u32) -> void = read_entry
ELISA
    } >"$metal_program"
    "$STAGE1" -Wnever-leak=strict -emit msl -o "$WORK/$order_name.metal" "$metal_program" >"$WORK/$order_name.msl.log" 2>&1 || {
        cat "$WORK/$order_name.msl.log" >&2
        fail "$order_name: -emit msl refused the program"
    }
    grep -q '^struct Settings__Inversion {$' "$WORK/$order_name.metal" || fail "$order_name: the struct is not written under its module's name"
    grep -q '^constant int Outcomes__Inversion__Inverted = 1;$' "$WORK/$order_name.metal" || fail "$order_name: the const enum is not written under its module's name"
    if [[ -n "$device_check" ]]; then
        status=0
        "$device_check" "$WORK/$order_name.metal" >"$WORK/$order_name.device.log" 2>&1 || status=$?
        [[ "$status" == 0 || "$status" == 2 ]] || { cat "$WORK/$order_name.device.log" >&2; fail "$order_name: the GPU's compiler refused the Metal source"; }
    fi

    python_program="$WORK/$order_name.python.elisa"
    {
        write_includes "$order"
        cat <<'ELISA'

export pymodule same_short_type_names:
    fn summary = Entry::summary
    fn outcome = Entry::outcome
    fn area = Entry::area
    fn made = Settings::made
ELISA
    } >"$python_program"
    "$STAGE1" -emit pymodule -o "$WORK/$order_name.json" "$python_program" >"$WORK/$order_name.pymodule.log" 2>&1 || {
        cat "$WORK/$order_name.pymodule.log" >&2
        fail "$order_name: -emit pymodule refused the program"
    }
    python3 - "$WORK/$order_name.json" <<'PY' || fail "$order_name: the Python module's manifest is wrong"
import json
import sys

manifest = json.load(open(sys.argv[1], encoding="utf-8"))
functions = {row["name"]: row for row in manifest["functions"]}
assert set(functions) == {"summary", "outcome", "area", "made"}, functions
assert [parameter["type"] for parameter in functions["summary"]["parameters"]] == ["bool", "u32"], functions["summary"]
structs = {(row["owner"], row["name"]): row for row in manifest["structs"]}
assert [field["name"] for field in structs[("Settings", "Inversion")]["fields"]] == ["correction", "block"], structs
PY

    if [[ "$python_module" == yes ]]; then
        mkdir -p "$WORK/$order_name"
        suffix="$("$PYTHON_BIN" -c 'import sysconfig; print(sysconfig.get_config_var("EXT_SUFFIX"))')"
        PYTHON_BIN="$PYTHON_BIN" PYTHON_CONFIG="$PYTHON_CONFIG" ELISA_CLANG="$CLANG" \
            "$STAGE1" -emit pymodule-so -o "$WORK/$order_name/same_short_type_names$suffix" "$python_program" >"$WORK/$order_name.so.log" 2>&1 || {
            cat "$WORK/$order_name.so.log" >&2
            fail "$order_name: -emit pymodule-so refused the program"
        }
        PYTHONPATH="$WORK/$order_name" "$PYTHON_BIN" -P - <<'PY' || fail "$order_name: the Python module read a type from the wrong module"
import same_short_type_names as module

assert module.outcome(True) == 1 and module.outcome(False) == 0
assert module.area() == 6
assert module.made(4) == {"correction": 1.5, "block": 4}, module.made(4)
assert module.summary(True, 4) == 261212, module.summary(True, 4)
assert module.summary(False, 4) == 101212, module.summary(False, 4)
PY
    fi
    echo "  $order_name: the NVIDIA kernel, the Metal kernel and the Python module accept it"
done
[[ -n "$device_check" ]] || echo "  no Swift compiler with Metal: the Metal source was not compiled"
[[ "$python_module" == yes ]] || echo "  no Python to build for: the Python module was not run"

# A field the struct does not declare is still refused, named by the struct's module path,
# and both compilers say so in the same words.
refused="$WORK/refused.elisa"
{
    write_includes "outcomes settings shapes entry"
    cat <<'ELISA'

def missing_field() -> u32:
    Settings::made(1).missing

def missing_method() -> u32:
    Settings::made(1).missing()

def missing_on_parameter(value: Settings::Inversion) -> u32:
    value.absent

def main() -> i32:
    0
ELISA
} >"$refused"
for compiler in stage0 stage1; do
    if [[ "$compiler" == stage0 ]]; then
        ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit obj -o "$WORK/refused.$compiler.o" "$refused" >"$WORK/refused.$compiler.log" 2>&1 && fail "stage0 accepted a missing field"
    else
        "$STAGE1" -emit obj -o "$WORK/refused.$compiler.o" "$refused" >"$WORK/refused.$compiler.log" 2>&1 && fail "stage1 accepted a missing field"
    fi
    grep -v 'warning:' "$WORK/refused.$compiler.log" | grep -o 'refused\.elisa:.*' | LC_ALL=C sort >"$WORK/refused.$compiler.errors"
done
cat >"$WORK/refused.expected" <<'TEXT'
refused.elisa:10:22-23: struct "Settings.Inversion" has no field "missing"
refused.elisa:13:10-11: struct "Settings.Inversion" has no field "absent"
refused.elisa:7:22-23: struct "Settings.Inversion" has no field "missing"
TEXT
cmp -s "$WORK/refused.stage0.errors" "$WORK/refused.expected" || { cat "$WORK/refused.stage0.errors" >&2; fail "stage0's refusal changed"; }
cmp -s "$WORK/refused.stage1.errors" "$WORK/refused.expected" || { cat "$WORK/refused.stage1.errors" >&2; fail "stage1 does not refuse the missing fields as stage0 does"; }
echo "  a missing field is refused by its struct's module path on both compilers"
echo "same short type names smoke OK"
