#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../../../../scripts/platform.sh"  # host flags/paths: scripts/platform.sh
# Where a fixed-size array `T[N]` is expected, a comprehension over a compile-time range
# `start..<end` fills it (docs/language/memory_and_ownership/fixed-array-comprehensions.md). Both compilers build
# test/parity/fixtures/array_comprehensions/filled.elisa, which fills arrays in every position
# that expects one, and the program returns 0 on both. Both refuse each comprehension in
# refused.elisa in the same words: a range of another length, and a comprehension that builds
# a darray or set. The programs named _namesakes give comprehensions to functions whose names
# other modules use as well.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
ELISACORE_BIN="${ELISACORE_BIN:-$ROOT/../../Go projects/Elisa-core/compiler/bin/elisac}"
FIXTURES="$ROOT/test/parity/fixtures/array_comprehensions"
CLANG="${ELISA_CLANG:-$ELISA_LLVM_BIN_DIR/clang}"
RUNTIME="$ROOT/build/runtime/elisacore_runtime.o"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fixed-array-comprehensions.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "fixed array comprehensions smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"
[[ -x "$ELISACORE_BIN" ]] || fail "stage0 unavailable at $ELISACORE_BIN"

# Compile SOURCE to an object with COMPILER (stage0 or stage1) at OPTIMIZATION, writing its
# diagnostics to LOG.
compile_object() {
    local compiler="$1" source="$2" object="$3" log="$4" optimization="$5"
    if [[ "$compiler" == stage0 ]]; then
        ELISACORE_BUILD_CACHE=0 "$ELISACORE_BIN" -emit obj "$optimization" -o "$object" "$source" >"$log" 2>&1
    else
        "$STAGE1" -emit obj "$optimization" -o "$object" "$source" >"$log" 2>&1
    fi
}

no_region='comprehension has no region to allocate in; it takes one from its destination: annotate the binding, use a matching return type, or store it in a struct field (a call argument supplies none)'
cat >"$WORK/refused.expected" <<TEXT
refused.elisa:15:22-23: array comprehension expects 5 elements, got 4
refused.elisa:20:15-16: array comprehension expects 4 elements, got 5
refused.elisa:24:12-13: array comprehension expects 4 elements, got 3
refused.elisa:27:5-6: array comprehension expects 4 elements, got 6
refused.elisa:30:19-20: array comprehension expects 4 elements, got 3
refused.elisa:33:52-53: array comprehension expects 4 elements, got 5
refused.elisa:37:69-70: array comprehension expects 2 elements, got 3
refused.elisa:43:9-10: array comprehension expects 2 elements, got 1
refused.elisa:47:22-23: $no_region
refused.elisa:47:5-11: variable "values" expects u32[4], got darray[u32]
refused.elisa:52:15-16: $no_region
refused.elisa:52:5-11: cannot assign darray[u32] to u32[4]
refused.elisa:56:5-11: return type expects u32[4], got darray[u32]
refused.elisa:59:5-6: return type expects u32[4], got darray[u32]
refused.elisa:62:19-20: argument 1 to "Shapes.total" expects u32[WIDTH], got darray[u32]
refused.elisa:62:19-20: $no_region
refused.elisa:65:52-53: struct literal field "items" expects u32[WIDTH], got darray[u32]
refused.elisa:69:22-23: $no_region
refused.elisa:69:5-11: variable "values" expects u32[4], got darray[int]
refused.elisa:73:22-23: $no_region
refused.elisa:73:5-11: variable "values" expects u32[4], got darray[u64]
refused.elisa:77:22-23: $no_region
refused.elisa:77:5-11: variable "values" expects u32[4], got darray[int]
refused.elisa:81:22-23: $no_region
refused.elisa:81:5-11: variable "values" expects u32[4], got darray[int]
refused.elisa:85:22-23: $no_region
refused.elisa:85:5-11: variable "values" expects u32[4], got set[int]
refused.elisa:90:22-23: $no_region
refused.elisa:90:5-11: variable "values" expects u32[4], got darray[u32]
refused.elisa:95:22-23: $no_region
refused.elisa:95:5-11: variable "values" expects u32[4], got darray[u32]
refused.elisa:99:22-23: $no_region
refused.elisa:99:5-11: variable "values" expects u32[N], got darray[u32]
refused.elisa:104:5-11: variable "values" expects u32[4], got darray[u32]
refused.elisa:109:9-15: variable "values" expects u32[4], got darray[u32]
TEXT
no_region_literal="${no_region/comprehension has/darray literal has}"
cat >"$WORK/refused_namesakes.expected" <<TEXT
refused_namesakes.elisa:22:19-20: array comprehension expects 4 elements, got 5
refused_namesakes.elisa:25:22-23: $no_region
refused_namesakes.elisa:28:22-23: $no_region_literal
refused_namesakes.elisa:28:41-42: $no_region_literal
refused_namesakes.elisa:31:30-31: $no_region
TEXT

for program in refused refused_namesakes; do
    LC_ALL=C sort "$WORK/$program.expected" >"$WORK/$program.stage0.sorted"
    # Stage1 builds what is given to a darray parameter in the region of the calling function.
    case "$program" in
        refused_namesakes) grep -v 'has no region to allocate in' "$WORK/$program.stage0.sorted" >"$WORK/$program.stage1.sorted" ;;
        *) cp "$WORK/$program.stage0.sorted" "$WORK/$program.stage1.sorted" ;;
    esac
    for compiler in stage0 stage1; do
        compile_object "$compiler" "$FIXTURES/$program.elisa" "$WORK/$program.$compiler.o" "$WORK/$program.$compiler.log" -O0 &&
            fail "$compiler accepted a comprehension a fixed-size array does not take in $program.elisa"
        grep -v 'warning:' "$WORK/$program.$compiler.log" | grep -o "$program\.elisa:.*" | LC_ALL=C sort >"$WORK/$program.$compiler.errors" || true
        cmp -s "$WORK/$program.$compiler.errors" "$WORK/$program.$compiler.sorted" || {
            diff "$WORK/$program.$compiler.sorted" "$WORK/$program.$compiler.errors" >&2 || true
            fail "$compiler does not refuse each comprehension of $program.elisa in the expected words"
        }
    done
done
echo "  each compiler refuses the comprehensions a fixed-size array does not take in the expected words"

for program in filled filled_namesakes; do
    for compiler in stage0 stage1; do
        for optimization in -O0 -O2; do
            built="$WORK/$program.$compiler$optimization"
            compile_object "$compiler" "$FIXTURES/$program.elisa" "$built.o" "$built.log" "$optimization" || {
                cat "$built.log" >&2
                fail "$compiler$optimization refused comprehensions that fill fixed-size arrays in $program.elisa"
            }
            if [[ -x "$CLANG" && -f "$RUNTIME" ]]; then
                "$CLANG" -o "$built" "$built.o" "$RUNTIME" || fail "$compiler$optimization: the $program program does not link"
                status=0
                "$built" || status=$?
                [[ "$status" == 0 ]] || fail "$compiler$optimization: the $program program returned $status, not 0"
            fi
        done
    done
done
[[ -x "$CLANG" && -f "$RUNTIME" ]] || echo "  no runtime object to link: the programs were not run"
echo "  both compilers fill fixed-size arrays from comprehensions over compile-time ranges"
echo "fixed array comprehensions smoke OK"
