#!/usr/bin/env bash
# `-emit msl` must write Metal Shading Language in which an exported
# `@callconv(gpu_kernel)` function is a kernel, each parameter is bound at the
# buffer of its position, a struct parameter is read from its buffer, the block
# barrier is a threadgroup barrier, a `BlockShared` global lives in the
# threadgroup's memory, a value assigned to `_` is evaluated and dropped,
# `name = value` declares `name` with the type of its value, a
# condition is written in one pair of parentheses, and constants are reached
# through paths two and three modules deep and through a path written from inside
# the enclosing module. A path resolves innermost module first, so a module's own
# nested module hides a top-level module of the same name. A fixed-size array
# `T[N]` is Metal's `array<T, N>`, as a local, a parameter or a result, its
# length arithmetic on constants is written as the number it folds to, and its
# literal is a brace initialiser. `zeroed` is `{}` for an array or a struct and
# `0` for a scalar, and `[]`, the zero-filled form of a fixed-size array, is `{}`.
# Only a short loop with constant bounds whose counter indexes
# an array the thread holds is marked `#pragma unroll`. A generic struct or
# function is a template, and a call writes the type arguments it names. A value
# parameter `N: usize` is the template's value `ulong N`: an array's length, a
# call's argument, and the bound of a loop over a held array that each instance
# unrolls. A loop that unrolls and holds another such loop is written out as
# copies of its body, guarded by its bound where a value parameter sets it. A named
# tuple type is a struct of its fields, written once however many places name it,
# a tuple literal is a brace initialiser, and a destructuring reads each target
# from the tuple the call returns. What
# Metal cannot express must be refused once, at the file and line of the construct,
# an included file's own name and line for a construct written there: among it
# atomic cells and a call that passes one, a call that leaves a type
# argument no parameter names, and a `break` or `continue` that leaves the
# loops inside a labelled loop.
# A buffer index that adds an unrolled counter to a base adds them in 64 bits, unless `-foverflow=wrap` asks for the wrap.
# Where the machine has a Metal GPU and a Swift compiler, the GPU's own compiler
# must accept the sources, the kernel's threads must share the memory when it
# runs, and the kernels that keep fixed-size arrays must scan their lines.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
STAGE1="$ROOT/scripts/elisac_stage1.sh"
SOURCE="$ROOT/test/repro/code_generation/gpu_and_host_targets/msl_kernel.elisa"
NESTED_SOURCE="$ROOT/test/parity/fixtures/msl/nested_const_module.elisa"
PASS_SOURCE="$ROOT/test/parity/fixtures/msl/pass_statement.elisa"
UNTYPED_SOURCE="$ROOT/test/parity/fixtures/msl/untyped_locals.elisa"
FOLDED_SOURCE="$ROOT/test/parity/fixtures/msl/folded_lengths.elisa"
ATOMIC_REFUSED="$ROOT/test/parity/fixtures/msl/atomic_cell_refused.elisa"
GENERIC_SOURCE="$ROOT/test/parity/fixtures/msl/generic_pair.elisa"
GENERIC_REFUSED="$ROOT/test/parity/fixtures/msl/generic_call_refused.elisa"
LABELS_REFUSED="$ROOT/test/parity/fixtures/msl/loop_labels_refused.elisa"
VALUES_SOURCE="$ROOT/test/parity/fixtures/msl/generic_values.elisa"
TUPLES_SOURCE="$ROOT/test/parity/fixtures/msl/named_tuples.elisa"
GPU_FIXTURES="$ROOT/test/parity/fixtures/gpu"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/msl-kernel.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT INT TERM HUP

fail() { echo "msl kernel smoke FAIL: $1" >&2; exit 1; }
[[ -x "${ELISA_STAGE1_BIN:-$ROOT/bin/elisac-stage1}" ]] || fail "stage1 unavailable"

kernel="$WORK/kernel.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$kernel" "$SOURCE" >"$WORK/compile.log" 2>&1 || {
    cat "$WORK/compile.log" >&2
    fail "the kernel did not compile"
}
grep -q '^kernel void relax(device float \* values \[\[buffer(0)\]\], device float \* totals \[\[buffer(1)\]\], constant Plan &plan \[\[buffer(2)\]\]' "$kernel" || fail "the kernel's parameters are not bound at their buffers"
grep -q '^struct Plan {' "$kernel" || fail "the struct parameter's type was not written"
grep -q '^constant float DAMPING = 0.5f;' "$kernel" || fail "the constant was not written"
grep -q 'threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup)' "$kernel" || fail "the block barrier is not a threadgroup barrier"
grep -q '^static float Relaxation__step(' "$kernel" || fail "the module's function was not written under its module's name"
grep -q 'thread_position_in_threadgroup' "$kernel" || fail "the kernel does not learn its thread's position"
grep -q '^    array<float, 64> block_sums;' "$kernel" || fail "the shared global is not a field of the shared struct"
grep -q 'threadgroup ElisaShared elisa_shared;' "$kernel" || fail "the kernel does not declare its threadgroup's memory"
grep -q 'elisa_shared.block_sums\[' "$kernel" || fail "the shared global is not reached through the shared struct"
grep -q 'mem_flags::mem_threadgroup' "$kernel" || fail "the block barrier does not order shared memory"
grep -q '^(void)(Relaxation__kept(' "$kernel" || fail "the value dropped with _ is not evaluated as a statement"
grep -q '^while (index < plan.count) {' "$kernel" || fail "the loop's condition is not written in one pair of parentheses, as Metal wants it"
echo "  Metal kernel emitted"

# `Layout::Slots::FIRST` names a constant of the const module `Slots` declared inside `Layout`.
nested="$WORK/nested.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$nested" "$NESTED_SOURCE" >"$WORK/nested.log" 2>&1 || {
    cat "$WORK/nested.log" >&2
    fail "a constant two modules deep could not be reached"
}
grep -q '^constant uint Layout__Slots__FIRST = 4;' "$nested" || fail "the nested module's constant was not written under both modules' names"
grep -q '^constant float Layout__Slots__SCALE = 2048.0f;' "$nested" || fail "the nested module's float constant was not written"
grep -q '^values\[Layout__Slots__FIRST\] = Layout__Slots__SCALE;' "$nested" || fail "the path two modules deep was not written as the constant's name"
echo "  constants two modules deep reached"

# `Outer::Middle::Inner::SLOT` from another module, and `Middle::Inner::SLOT` from inside `Outer`, both name `Outer__Middle__Inner__SLOT`.
for fixture in const_three_modules_deep const_path_from_enclosing_module; do
    "$STAGE1" -Wnever-leak=strict -emit msl -o "$WORK/$fixture.metal" "$GPU_FIXTURES/$fixture.elisa" >"$WORK/$fixture.log" 2>&1 || {
        cat "$WORK/$fixture.log" >&2
        fail "$fixture could not reach its constants"
    }
    grep -q '^values\[Outer__Middle__Inner__SLOT\] = Outer__Middle__Inner__GAIN;' "$WORK/$fixture.metal" || fail "$fixture did not write its path as the constant's name"
done
echo "  constants three modules deep and from the enclosing module reached"

# Inside `Outer`, `Inner::GAIN` and `Scale::factor()` name Outer's own modules, not the top-level ones.
hidden="$WORK/path_hidden_by_inner_module.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$hidden" "$GPU_FIXTURES/path_hidden_by_inner_module.elisa" >"$WORK/hidden.log" 2>&1 || {
    cat "$WORK/hidden.log" >&2
    fail "a path hidden by an inner module could not be written"
}
grep -q '^values\[Outer__Inner__SLOT\] = (Outer__Inner__GAIN \* Outer__Scale__factor(' "$hidden" || fail "a path inside Outer did not resolve to Outer's own module first"
echo "  paths resolve innermost module first"

# `f32[8]` as a local written with a literal, and `f32[LOADS]` as a function's result bound by its caller.
for fixture in fixed_array_local fixed_array_returned; do
    "$STAGE1" -Wnever-leak=strict -emit msl -o "$WORK/$fixture.metal" "$GPU_FIXTURES/$fixture.elisa" >"$WORK/$fixture.log" 2>&1 || {
        cat "$WORK/$fixture.log" >&2
        fail "$fixture could not be written"
    }
done
grep -q '^array<float, 8> inputs = {0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f};' "$WORK/fixed_array_local.metal" || fail "the fixed array local was not a Metal array with a brace initialiser"
grep -q '^static array<float, 8> Ahead__loaded(' "$WORK/fixed_array_returned.metal" || fail "the function does not return a Metal array whose length is the constant's value"
grep -q '^array<float, 8> inputs = Ahead__loaded(' "$WORK/fixed_array_returned.metal" || fail "the caller does not bind the array the function returns"
# A buffer index whose sum does not end in the counter of a loop that unrolls keeps its 32 bits.
grep -q '^inputs\[ahead\] = tape\[(line + ' "$WORK/fixed_array_local.metal" || fail "a strided index into a buffer is not summed in 32 bits"
echo "  fixed-size arrays written"

# `f32[LOADS * 2]`, `f32[WIDE]` for `WIDE = LOADS << 1`, and `f32[Sizes::BASE + 1]` are written with the lengths they fold to.
folded="$WORK/folded_lengths.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$folded" "$FOLDED_SOURCE" >"$WORK/folded.log" 2>&1 || {
    cat "$WORK/folded.log" >&2
    fail "arrays whose lengths are arithmetic on constants could not be written"
}
[[ "$(grep -c '^array<float, 8> \(doubled\|shifted\) = {};$' "$folded")" == 2 ]] || fail "a length of LOADS * 2 or LOADS << 1 was not written as 8"
grep -q '^array<float, 4> spare = {};$' "$folded" || fail "a length of Sizes::BASE + 1 was not written as 4"
echo "  lengths folded from arithmetic on constants"

# `zeroed` for an array, a struct and scalars, declared and assigned.
zeroed="$WORK/zeroed_values.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$zeroed" "$GPU_FIXTURES/zeroed_values.elisa" >"$WORK/zeroed.log" 2>&1 || {
    cat "$WORK/zeroed.log" >&2
    fail "zeroed values could not be written"
}
! grep -q 'zeroed;' "$zeroed" || fail "zeroed was copied through as a name Metal does not know"
grep -q '^array<float, 8> values = {};' "$zeroed" || fail "a zeroed array is not an empty brace initialiser"
grep -q '^Zeroes__Pair pair = {};' "$zeroed" || fail "a zeroed struct is not an empty brace initialiser"
grep -q '^half narrow = 0;' "$zeroed" || fail "a zeroed half is not 0"
grep -q '^spare = {};' "$zeroed" || fail "an array assigned zeroed is not assigned an empty brace initialiser"
grep -q '^extra = 0;' "$zeroed" || fail "a scalar assigned zeroed is not assigned 0"
echo "  zeroed values written"

# `[]` for a fixed-size array, as a loop's header accumulator and assigned.
zero_filled="$WORK/zero_filled_values.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$zero_filled" "$GPU_FIXTURES/zero_filled_values.elisa" >"$WORK/zero_filled.log" 2>&1 || {
    cat "$WORK/zero_filled.log" >&2
    fail "zero-filled arrays could not be written"
}
grep -q '^array<float, 8> values = {};' "$zero_filled" || fail "a loop's [] accumulator is not an empty brace initialiser"
grep -q '^spare = {};' "$zero_filled" || fail "an array assigned [] is not assigned an empty brace initialiser"
echo "  [] written as a zero-filled array"

# Of the fixture's four loops, only the short one over an array the thread holds is unrolled.
unrolled="$WORK/unrolled_loops.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$unrolled" "$GPU_FIXTURES/unrolled_loops.elisa" >"$WORK/unrolled.log" 2>&1 || {
    cat "$WORK/unrolled.log" >&2
    fail "the unrolled loops could not be written"
}
[[ "$(grep -c '^#pragma unroll$' "$unrolled")" == 1 ]] || fail "a loop other than the short one over a held array is marked to unroll"
grep -A1 '^#pragma unroll$' "$unrolled" | grep -q '^for (.* short_turn = 0,' || fail "the short loop over a held array is not marked to unroll"
echo "  short loops over held arrays unrolled"

# `pass` is written as nothing, so the branch it stands in is empty.
passed="$WORK/pass_statement.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$passed" "$PASS_SOURCE" >"$WORK/pass.log" 2>&1 || {
    cat "$WORK/pass.log" >&2
    fail "a kernel with pass could not be written"
}
grep -A1 '^if (' "$passed" | grep -q '^} else {$' || fail "the branch holding pass is not empty"
echo "  pass written as nothing"

# `name = value` declares `name` with its value's type.
untyped="$WORK/untyped_locals.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$untyped" "$UNTYPED_SOURCE" >"$WORK/untyped.log" 2>&1 || {
    cat "$WORK/untyped.log" >&2
    fail "a kernel with untyped locals could not be written"
}
grep -q '^auto index = ' "$untyped" || fail "the new untyped local is not declared"
grep -q '^auto scale = ' "$untyped" || fail "the untyped local holding a choice is not declared"
echo "  untyped locals declared"

# `Pair[T]` and the functions over it are templates; `Pair[f32]` is `Pair<float>`, and `larger[u32](whole)` names its type argument.
generic="$WORK/generic_pair.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$generic" "$GENERIC_SOURCE" >"$WORK/generic.log" 2>&1 || {
    cat "$WORK/generic.log" >&2
    fail "the generic struct and functions could not be written"
}
grep -A1 '^template <typename T>$' "$generic" | grep -q '^struct Pairs__Pair {$' || fail "the generic struct is not a template"
grep -A1 '^template <typename T>$' "$generic" | grep -q '^static T Pairs__larger(Pairs__Pair<T> pair, ' || fail "the generic function is not a template over the generic struct"
grep -q '^Pairs__Pair<float> floats = Pairs__paired(values\[index\], ' "$generic" || fail "the struct's instance is not written with its type argument"
grep -q '^Pairs__larger(floats, elisa_launch);$' "$generic" || fail "a call that names no type arguments does not leave them to Metal's compiler"
grep -q '^Pairs__larger<uint>(whole, elisa_launch);$' "$generic" || fail "a call that names its type argument does not write it"
echo "  generic structs and functions written as templates"

# `summed[N: usize]` and `doubled[N: usize]` are templates over `ulong N`; `f32[N]` is `array<float, N>`; calls write
# the value a literal, a constant or the caller's own parameter names; loops bounded by N or `2 * N` over held arrays unroll,
# as do the loops of `paired`, which each carry an array named `held` of a different length. The loops of `crossed`
# that hold loops which unroll are written out: one bounded by N as 32 guarded copies and a loop for the trips past
# them, one bounded by constants as a copy for each of its two trips; the loops inside stay marked. The array of
# `grouped` is `array<float, (SIZE * FEATURES)>`, arithmetic on two value parameters.
values="$WORK/generic_values.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$values" "$VALUES_SOURCE" >"$WORK/values.log" 2>&1 || {
    cat "$WORK/values.log" >&2
    fail "the functions with value parameters could not be written"
}
grep -A1 '^template <ulong N>$' "$values" | grep -q '^static float Windows__summed(const device float \* values, uint first, ElisaLaunch elisa_launch) {$' || fail "the function with a value parameter is not a template over its value"
grep -q '^array<float, N> held = {};$' "$values" || fail "an array whose length is a value parameter is not written with it"
grep -q 'Windows__summed<4>(values, index, elisa_launch) + Windows__summed<8>(values, index, elisa_launch)' "$values" || fail "a call does not write the value its literal or constant names"
grep -q 'Windows__doubled<2>(values, index, elisa_launch)' "$values" || fail "a call does not write the value of a second template"
grep -q '^return (Windows__summed<N>(values, first, elisa_launch) + folded\[0\]);$' "$values" || fail "a call inside a template does not pass on its own value parameter"
[[ "$(grep -A1 '^#pragma unroll$' "$values" | grep -c '^for (.* item = ')" == 5 ]] || fail "the loops bounded by value parameters over held arrays are not all marked to unroll"
grep -A1 '^const decltype((0) + (N)) step = 31;$' "$values" | grep -q '^if (step < (N)) {$' || fail "the loop bounded by N that holds a loop to unroll is not written out as guarded copies"
grep -q '^for (decltype((0) + (N)) step = 0 + 32, elisa_end_step = N; step < elisa_end_step; ++step) {$' "$values" || fail "the trips past the guarded copies have no loop"
grep -q '^const decltype((0) + (2)) part = 1;$' "$values" || fail "the loop over constants that holds a loop to unroll is not written out"
! grep -q 'part = 2;' "$values" || fail "the loop over constants is written out past its last trip"
marked="$(grep -A1 '^#pragma unroll$' "$values")"
! grep -Eq ' (step|part) = ' <<<"$marked" || fail "a loop that is written out is still marked to unroll"
[[ "$(grep -c '^for (.* column = 0, ' <<<"$marked")" == "$(grep -c '^for (.* column = 0, ' "$values")" ]] || fail "a loop inside a loop written out is not marked to unroll"
grep -A2 '^array<float, 8> held = {};$' "$values" | grep -q '^#pragma unroll$' || fail "a loop over an array it carries, under a name another loop's array shares, is not marked to unroll"
grep -A1 '^#pragma unroll$' "$values" | grep -q '^for (decltype((0) + ((2 \* N))) item = 0, elisa_end_item = (2 \* N); ' || fail "the loop bounded by arithmetic on a value parameter is not marked to unroll"
grep -q '^array<float, (SIZE \* FEATURES)> kept = {};$' "$values" || fail "an array whose length is arithmetic on value parameters is not written with that arithmetic"
grep -q 'Windows__grouped<2, 3>(values, index, elisa_launch)' "$values" || fail "a call does not write the values of two value parameters"
# A buffer index that adds an unrolled counter to a base adds them in 64 bits, where overflow cannot wrap them;
# `-foverflow=wrap` asks for the wrap, so there the sum keeps 32 bits.
grep -q '^held\[item\] = values\[(ulong)(first) + (ulong)(((uint)(item)))\];$' "$values" || fail "a buffer index that adds an unrolled counter is not summed in 64 bits"
"$STAGE1" -Wnever-leak=strict -foverflow=wrap -emit msl -o "$WORK/wrapped_values.metal" "$VALUES_SOURCE" >"$WORK/wrapped.log" 2>&1 || {
    cat "$WORK/wrapped.log" >&2
    fail "the functions with value parameters could not be written with -foverflow=wrap"
}
grep -q '^held\[item\] = values\[(first + ((uint)(item)))\];$' "$WORK/wrapped_values.metal" || fail "with -foverflow=wrap a buffer index does not keep its 32-bit sum"
echo "  value parameters written as template values"

# Named tuples, as an alias's type, a result, a local, a literal and a destructuring.
tuples="$WORK/named_tuples.metal"
"$STAGE1" -Wnever-leak=strict -emit msl -o "$tuples" "$TUPLES_SOURCE" >"$WORK/tuples.log" 2>&1 || {
    cat "$WORK/tuples.log" >&2
    fail "named tuples could not be written"
}
[[ "$(grep -c '^struct ElisaTuple_uint_low_uint_high {$' "$tuples")" == 1 ]] || fail "a tuple type named in three places is not one struct written once"
grep -q '^struct ElisaTuple_uint_width_uint_height {$' "$tuples" || fail "the tuple type an alias names is not a struct"
grep -q '^return {side, (side + 1)};$' "$tuples" || fail "a tuple literal is not a brace initialiser"
grep -q '^auto low = elisa_tuple_[0-9_]*\.low;$' "$tuples" || fail "a destructuring does not read its target from the returned tuple"
grep -q '^ElisaTuple_uint_low_uint_high sides = Shapes__corners(' "$tuples" || fail "a tuple-typed local is not declared with its struct"
echo "  named tuples written as structs"

# A call that leaves a type argument no parameter names is refused at its line.
if "$STAGE1" -emit msl -o "$WORK/generic_refused.metal" "$GENERIC_REFUSED" >"$WORK/generic_refused.log" 2>&1; then
    fail "a call without the type argument no parameter names was accepted"
fi
grep -q "/generic_call_refused\\.elisa:13: error: -emit msl cannot express a call without type arguments to the generic function \`tagged\`$" "$WORK/generic_refused.log" || { cat "$WORK/generic_refused.log" >&2; fail "the call without its type argument was not refused at its line"; }
[[ "$(grep -c 'error:' "$WORK/generic_refused.log")" == 1 ]] || { cat "$WORK/generic_refused.log" >&2; fail "more than the call without its type argument was refused"; }
echo "  calls without their type arguments refused"

# A `break` or `continue` that names a loop around the innermost one is refused at its line; one that names the innermost loop is a plain `break`.
if "$STAGE1" -emit msl -o "$WORK/labels_refused.metal" "$LABELS_REFUSED" >"$WORK/labels_refused.log" 2>&1; then
    fail "a break out of the loops inside a labelled loop was accepted"
fi
grep -q "/loop_labels_refused\\.elisa:10: error: -emit msl cannot express a \`break\` out of the loops inside the loop labelled \`'rows\`$" "$WORK/labels_refused.log" || { cat "$WORK/labels_refused.log" >&2; fail "the break out of the inner loop was not refused at its line"; }
grep -q "/loop_labels_refused\\.elisa:11: error: -emit msl cannot express a \`continue\` out of the loops inside the loop labelled \`'rows\`$" "$WORK/labels_refused.log" || { cat "$WORK/labels_refused.log" >&2; fail "the continue out of the inner loop was not refused at its line"; }
[[ "$(grep -c 'error:' "$WORK/labels_refused.log")" == 2 ]] || { cat "$WORK/labels_refused.log" >&2; fail "a break that names the innermost loop was refused"; }
echo "  breaks out of inner loops refused"

# Atomic cells, and a call that passes one, are refused at their lines, and the standard library's atomic operations are never written.
if "$STAGE1" -emit msl -o "$WORK/atomic.metal" "$ATOMIC_REFUSED" >"$WORK/atomic.log" 2>&1; then
    fail "a kernel with an atomic cell was accepted"
fi
grep -q "/atomic_cell_refused\\.elisa:7: error: -emit msl cannot express the atomic type \`AtomicCell\`$" "$WORK/atomic.log" || { cat "$WORK/atomic.log" >&2; fail "the atomic cell was not refused at the kernel's line"; }
grep -q "/atomic_cell_refused\\.elisa:9: error: -emit msl cannot express a call that passes an atomic cell to \`grid_barrier\`$" "$WORK/atomic.log" || fail "the grid barrier was not refused at its call"
! grep -v '/atomic_cell_refused\.elisa:' "$WORK/atomic.log" | grep -q 'error:' || { cat "$WORK/atomic.log" >&2; fail "the standard library's atomic operations were written"; }
echo "  atomic cells refused"

# Metal has no double precision, so a kernel that uses it is refused by name.
printf 'include "std:gpu.elisa"\n\n@callconv(gpu_kernel)\ndef widen_entry(values: mutable f32&, totals: mutable f64&) -> void:\n    totals[0] <- values[0].f64()\n\nexport fn widen(values: mutable f32&, totals: mutable f64&) -> void = widen_entry\n' >"$WORK/double.elisa"
if "$STAGE1" -emit msl -o "$WORK/double.metal" "$WORK/double.elisa" >"$WORK/double.log" 2>&1; then
    fail "a kernel that uses double precision was accepted"
fi
grep -q 'error: -emit msl cannot express the type `f64`' "$WORK/double.log" || fail "the refusal did not name the type"
grep -q "/double\\.elisa:4: error: -emit msl cannot express the type \`f64\`$" "$WORK/double.log" || fail "the refused parameter type was not reported at the kernel's line"
[[ "$(grep -c "/double\\.elisa:4: error: -emit msl cannot express the type \`f64\`$" "$WORK/double.log")" == 1 ]] || fail "the refused parameter type, written in both the kernel and its function, was reported more than once"
grep -q "/double\\.elisa:5: error: -emit msl cannot express the method \`f64\`$" "$WORK/double.log" || fail "the refused conversion was not reported at its statement's line"
[[ ! -s "$WORK/double.metal" ]] || fail "a refused kernel still wrote Metal source"
echo "  double precision refused at its lines"

# A construct in an included file is reported at that file's own name and line.
printf 'def widened(value: f32) -> f32:\n    total: mutable f32 = value\n    total <- (total.f64() * 2.0).f32()\n    total\n' >"$WORK/widening.elisa"
printf 'include "std:gpu.elisa"\ninclude "./widening.elisa"\n\n@callconv(gpu_kernel)\ndef widen_entry(values: mutable f32&) -> void:\n    values[0] <- widened(values[0])\n\nexport fn widen(values: mutable f32&) -> void = widen_entry\n' >"$WORK/included.elisa"
if "$STAGE1" -emit msl -o "$WORK/included.metal" "$WORK/included.elisa" >"$WORK/included.log" 2>&1; then
    fail "a kernel whose included function uses double precision was accepted"
fi
grep -q "/widening\\.elisa:3: error: -emit msl cannot express the method \`f64\`$" "$WORK/included.log" || { cat "$WORK/included.log" >&2; fail "the refusal in the included file was not reported at that file's line"; }
echo "  a refusal in an included file reported at that file's line"

# A program with no kernel has nothing to write.
printf 'def twice(value: i32) -> i32:\n    return value + value\n\nexport fn twice_exported(value: i32) -> i32 = twice\n' >"$WORK/host.elisa"
if "$STAGE1" -emit msl -o "$WORK/host.metal" "$WORK/host.elisa" >"$WORK/host.log" 2>&1; then
    fail "a program without a kernel was accepted"
fi
grep -q 'exports no function marked @callconv(gpu_kernel)' "$WORK/host.log" || fail "the refusal did not say that a kernel is missing"
echo "  program without a kernel refused"

if command -v swiftc >/dev/null 2>&1 && swiftc -O -o "$WORK/device_check" "$ROOT/test/parity/webassembly_and_gpu/gpu_kernels/msl_device_check.swift" >"$WORK/swift.log" 2>&1; then
    status=0
    "$WORK/device_check" "$kernel" relax >"$WORK/device.log" 2>&1 || status=$?
    if [[ "$status" == 2 ]]; then
        echo "  no Metal GPU: device compile skipped"
    else
        [[ "$status" == 0 ]] || { cat "$WORK/device.log" >&2; fail "the GPU's compiler refused the source"; }
        grep -qx 'relax' "$WORK/device.log" || fail "the GPU's compiler found no kernel named relax"
        grep -qx "every thread saw the block's sum" "$WORK/device.log" || { cat "$WORK/device.log" >&2; fail "the threads did not share the block's memory"; }
        "$WORK/device_check" "$nested" >"$WORK/nested_device.log" 2>&1 || { cat "$WORK/nested_device.log" >&2; fail "the GPU's compiler refused the constants two modules deep"; }
        grep -qx 'fill_values' "$WORK/nested_device.log" || fail "the GPU's compiler found no kernel named fill_values"
        for fixture in const_three_modules_deep const_path_from_enclosing_module path_hidden_by_inner_module; do
            "$WORK/device_check" "$WORK/$fixture.metal" >"$WORK/$fixture.device.log" 2>&1 || { cat "$WORK/$fixture.device.log" >&2; fail "the GPU's compiler refused $fixture"; }
            grep -qx 'fill_values' "$WORK/$fixture.device.log" || fail "the GPU's compiler found no kernel named fill_values in $fixture"
        done
        "$WORK/device_check" "$generic" >"$WORK/generic.device.log" 2>&1 || { cat "$WORK/generic.device.log" >&2; fail "the GPU's compiler refused the templates"; }
        grep -qx 'larger_of' "$WORK/generic.device.log" || fail "the GPU's compiler found no kernel named larger_of"
        "$WORK/device_check" "$values" >"$WORK/values.device.log" 2>&1 || { cat "$WORK/values.device.log" >&2; fail "the GPU's compiler refused the templates over values"; }
        grep -qx 'windowed' "$WORK/values.device.log" || fail "the GPU's compiler found no kernel named windowed"
        "$WORK/device_check" "$tuples" >"$WORK/tuples.device.log" 2>&1 || { cat "$WORK/tuples.device.log" >&2; fail "the GPU's compiler refused the named tuples"; }
        grep -qx 'areas' "$WORK/tuples.device.log" || fail "the GPU's compiler found no kernel named areas"
        "$WORK/device_check" "$folded" >"$WORK/folded.device.log" 2>&1 || { cat "$WORK/folded.device.log" >&2; fail "the GPU's compiler refused the folded lengths"; }
        grep -qx 'folded' "$WORK/folded.device.log" || fail "the GPU's compiler found no kernel named folded"
        "$WORK/device_check" "$passed" >"$WORK/pass.device.log" 2>&1 || { cat "$WORK/pass.device.log" >&2; fail "the GPU's compiler refused the kernel with pass"; }
        grep -qx 'clear_positive' "$WORK/pass.device.log" || fail "the GPU's compiler found no kernel named clear_positive"
        "$WORK/device_check" "$untyped" >"$WORK/untyped.device.log" 2>&1 || { cat "$WORK/untyped.device.log" >&2; fail "the GPU's compiler refused the untyped locals"; }
        grep -qx 'scaled' "$WORK/untyped.device.log" || fail "the GPU's compiler found no kernel named scaled"
        "$WORK/device_check" "$unrolled" >"$WORK/unrolled.device.log" 2>&1 || { cat "$WORK/unrolled.device.log" >&2; fail "the GPU's compiler refused the unrolled loops"; }
        grep -qx 'unrolled_scan' "$WORK/unrolled.device.log" || fail "the GPU's compiler found no kernel named unrolled_scan"
        for entry in "fixed_array_local:ahead_chunks" "fixed_array_returned:ahead_steps" "zeroed_values:zeroed_scan" "zero_filled_values:zeroed_scan"; do
            fixture="${entry%%:*}"
            "$WORK/device_check" "$WORK/$fixture.metal" "${entry#*:}" >"$WORK/$fixture.device.log" 2>&1 || { cat "$WORK/$fixture.device.log" >&2; fail "$fixture did not compile or did not scan its lines on the GPU"; }
            grep -Eqx 'every line was scanned|every zeroed value was zero' "$WORK/$fixture.device.log" || fail "$fixture did not run on the GPU"
        done
        echo "  the GPU's compiler accepts every source, the threads share the block's memory, the fixed-size arrays scan their lines, and zeroed and zero-filled values are zero"
    fi
else
    echo "  no Swift compiler with Metal: device compile skipped"
fi
echo "msl kernel smoke OK"
