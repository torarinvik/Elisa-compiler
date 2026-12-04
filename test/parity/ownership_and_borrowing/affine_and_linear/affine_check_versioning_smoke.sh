#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# The affine check versioning (src/backend/llvm_passes/affine_checks/) at run time, from
# stage1 at -O2 and -O3: strided reads, four-element slices and reads in runs of four
# (`k / 4` and `k % 4`) of a 64-element view, with the start, stride and count read at
# run time so that the loops keep their checks and are versioned. A loop whose last index lands in bounds, on the last element or short of
# it, must give its sum; one whose last index or slice end lands past the view must trap
# as the checked loop would. The emitted IR must hold the checked copy, so the pass ran.
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$REPO_ROOT/bin/elisac-stage1"
RUNTIME="$REPO_ROOT/build/runtime/elisacore_runtime.o"
[[ -x "$STAGE1" ]] || { echo "affine check smoke: no stage1 product at $STAGE1" >&2; exit 2; }
[[ -f "$RUNTIME" ]] || { echo "affine check smoke: no runtime object at $RUNTIME" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP
failed=0
bash "$REPO_ROOT/scripts/write_profiler_hook_fallbacks.sh" >"$WORK/hooks.c"

# One program per sum and case. The start, stride and count go through a C call, so
# neither is known to the compiler.
program() {   # $1 = the summing function, $2 = start, $3 = stride, $4 = count
    cat <<SRC
extern atoi(text: cstr) -> i32

# The sum of data[start + k * stride] for k below count.
def strided_sum(data: view[u32], start: usize, stride: usize, count: usize) -> u64:
    for k in 0..<count |total: u64 = 0| -> total:
        total <- total + data[start + k * stride].u64()

# The sum of the last element of each slice data[start + k * stride:start + k * stride + 4].
def slice_sum(data: view[u32], start: usize, stride: usize, count: usize) -> u64:
    for k in 0..<count |total: u64 = 0| -> total:
        offset: usize = start + k * stride
        row: view[u32] = data[offset:offset + 4]
        total <- total + row[3].u64()

# The sum of data[start + (k / 4) * stride + k % 4] for k below count: runs of four, stride apart.
def run_sum(data: view[u32], start: usize, stride: usize, count: usize) -> u64:
    for k in 0..<count |total: u64 = 0| -> total:
        total <- total + data[start + (k / 4) * stride + k % 4].u64()

def main() -> i64:
    values: mutable darray[u32] = []
    for index in 0..<64 |values|:
        values.push(index.u32())
    start: usize = atoi("$2").usize()
    stride: usize = atoi("$3").usize()
    count: usize = atoi("$4").usize()
    total: u64 = $1(values[0:values.count], start, stride, count)
    (total % 251).i64()
SRC
}

build() {   # $1 = opt, $2 = source, $3 = exe; prints the first failure line
    "$STAGE1" -emit obj "$1" -o "$3.o" "$2" >"$3.log" 2>&1 || { head -n 1 "$3.log"; return 1; }
    clang $ELISA_LD_DEAD_STRIP $ELISA_LINK_EXE_FLAGS -o "$3" "$3.o" "$WORK/hooks.c" "$RUNTIME" >>"$3.log" 2>&1 || { grep -m1 -i error "$3.log"; return 1; }
}

# A trap is SIGILL (ud2) on x86-64 and SIGTRAP (brk) on AArch64: 128 + 4 or 128 + 5.
expect() {   # $1 = summing function, $2 = opt, $3 = start, $4 = stride, $5 = count, $6 = wanted status or "trap"
    local exe="$WORK/$1_${2#-}_$3_$4_$5" reason status
    program "$1" "$3" "$4" "$5" >"$exe.elisa"
    if ! reason="$(build "$2" "$exe.elisa" "$exe")"; then
        echo "affine check smoke FAILED: $1 $2 did not build: $reason" >&2
        failed=$((failed + 1)); return
    fi
    # Run in a subshell whose error output goes nowhere, which keeps the shell's own report
    # of a trapped program out of the output.
    { status=$("$exe" >/dev/null 2>&1; echo $?); } 2>/dev/null
    if [[ "$6" == trap && ( "$status" -eq 132 || "$status" -eq 133 ) ]]; then
        return
    fi
    if [[ "$status" != "$6" ]]; then
        echo "affine check smoke FAILED: $1 $2 start $3 stride $4 count $5 exited $status, want $6" >&2
        failed=$((failed + 1))
    fi
}

# The sum of value(start + k * stride + offset) for k below count, as the program returns it.
wanted() {   # $1 = start, $2 = stride, $3 = count, $4 = offset
    local total=0 k
    for ((k = 0; k < $3; k++)); do total=$((total + $1 + k * $2 + $4)); done
    echo $((total % 251))
}

# As `wanted`, for the runs of four that run_sum reads.
wanted_runs() {   # $1 = start, $2 = stride, $3 = count
    local total=0 k
    for ((k = 0; k < $3; k++)); do total=$((total + $1 + (k / 4) * $2 + k % 4)); done
    echo $((total % 251))
}

for summing in strided_sum slice_sum run_sum; do
    for opt in -O2 -O3; do
        program "$summing" 3 5 12 >"$WORK/$summing.elisa"
        if ! "$STAGE1" -emit llvm "$opt" -o "$WORK/$summing.ll" "$WORK/$summing.elisa" >/dev/null 2>&1 || ! grep -q '\.checked' "$WORK/$summing.ll"; then
            echo "affine check smoke FAILED: $summing $opt: no checked copy in the emitted IR" >&2
            failed=$((failed + 1))
        fi
        expect "$summing" "$opt" 3 5 0 0
        if [[ "$summing" == strided_sum ]]; then
            expect "$summing" "$opt" 3 5 12 "$(wanted 3 5 12 0)"
            expect "$summing" "$opt" 3 5 13 "$(wanted 3 5 13 0)"    # the last index is the last element
            expect "$summing" "$opt" 4 5 13 trap                    # the last index is one past it
        elif [[ "$summing" == run_sum ]]; then
            expect "$summing" "$opt" 3 16 15 "$(wanted_runs 3 16 15)"
            expect "$summing" "$opt" 12 16 16 "$(wanted_runs 12 16 16)"   # the last read is the last element
            expect "$summing" "$opt" 13 16 16 trap                        # the last read is one past it
        else
            expect "$summing" "$opt" 3 5 12 "$(wanted 3 5 12 3)"
            expect "$summing" "$opt" 0 5 13 "$(wanted 0 5 13 3)"    # the last slice ends at the view's end
            expect "$summing" "$opt" 1 5 13 trap                    # the last slice is clamped short
        fi
    done
done

if [[ "$failed" -ne 0 ]]; then
    echo "affine check smoke FAILED: $failed check(s)" >&2
    exit 1
fi
echo "affine check smoke OK: versioned strided reads, slices and runs sum in bounds and trap past them at -O2 and -O3"
