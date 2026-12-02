#!/usr/bin/env python3
"""Check which loops the private array unroll marks, and a compiled lanes kernel at -O2.

An innermost loop that one exit stops after a known number of iterations, at most 64,
whose own values index an array its function allocates is marked `llvm.loop.unroll.full`.
A loop that indexes an array it was handed, indexes with a value from outside the loop,
runs too many times, runs a number of times known only as a bound, calls a function, or
already has loop metadata is left alone, and LLVM unrolls every loop it marks.
"""
import re
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from elisa_llvm_pass import COMPILER, run_pass

UNROLL_FULL = '!"llvm.loop.unroll.full"'


def module(trips='12', size=12, slot_base='%totals', slot_index='%lane', metadata='', bound='', call=''):
    """A feature loop around a lane loop that adds a row of the weights to each lane's total."""
    array_index = 'i64 0, ' if slot_base == '%totals' else ''
    slot_type = f'[{size} x float]' if slot_base == '%totals' else 'float'
    marker = ', !llvm.loop !0' if metadata else ''
    return f'''target triple = "x86_64-unknown-linux-gnu"
declare void @llvm.memset.p0.i64(ptr, i8, i64, i1 immarg)
declare i64 @llvm.umin.i64(i64, i64)
declare void @observe(float)
define float @lanes(ptr %weights, ptr %handed, i64 %width, i64 %count, i64 %pick) {{
entry:
  %totals = alloca [{size} x float], align 4
  call void @llvm.memset.p0.i64(ptr %totals, i8 0, i64 {4 * size}, i1 false)
  br label %feature
feature:
  %column = phi i64 [ 0, %entry ], [ %next.column, %feature.end ]
{bound}  br label %lane.body
lane.body:
  %lane = phi i64 [ 0, %feature ], [ %next.lane, %lane.body ]
  %slot = getelementptr {slot_type}, ptr {slot_base}, {array_index}i64 {slot_index}
  %total = load float, ptr %slot, align 4
  %row = mul i64 %lane, %width
  %position = add i64 %row, %column
  %weight.address = getelementptr float, ptr %weights, i64 %position
  %weight = load float, ptr %weight.address, align 4
  %sum = fadd float %total, %weight
  store float %sum, ptr %slot, align 4
{call}  %next.lane = add nuw nsw i64 %lane, 1
  %more.lanes = icmp ult i64 %next.lane, {trips}
  br i1 %more.lanes, label %lane.body, label %feature.end{marker}
feature.end:
  %next.column = add nuw i64 %column, 1
  %more.columns = icmp ult i64 %next.column, %width
  br i1 %more.columns, label %feature, label %done
done:
  %first = load float, ptr %totals, align 4
  ret float %first
}}
{metadata}'''


MARKED = '!0 = distinct !{!0, !1}\n!1 = !{!"llvm.loop.mustprogress"}\n'

CASES = {
    'twelve lanes': (module(), 1),
    'sixty-four lanes': (module(trips='64', size=64), 1),
    'handed array': (module(slot_base='%handed'), 0),
    'index from outside': (module(slot_index='%pick'), 0),
    'hundred lanes': (module(trips='100', size=100), 0),
    'unknown lanes': (module(trips='%count'), 0),
    'already marked': (module(metadata=MARKED), 0),
    'lanes up to a bound': (module(trips='%limit', bound='  %limit = call i64 @llvm.umin.i64(i64 %count, i64 12)\n'), 0),
    'lanes that call': (module(call='  call void @observe(float %sum)\n'), 0),
}

for name, (ir, want) in CASES.items():
    got, result = run_pass('private-array-unroll', ir)
    assert got == want, (name, got, result)
    assert (UNROLL_FULL in result) == bool(want), (name, result)
    print('PASS', name)

# Compiled: twelve running totals of four samples of three weight rows. Unrolled, the
# totals leave the stack for registers and the feature loop around them vectorizes.
SOURCE = '''const RUNS: usize = 4

@fast_math
def sums[Size: usize](weights: view[f32], inputs: view[f32], starts: f32[Size], width: usize) -> f32[Size]:
    requires (Size / RUNS) * width <= weights.len and RUNS * width <= inputs.len
    for feature in 0..<width |totals: f32[Size] = starts| -> totals:
        for lane in 0..<Size:
            totals[lane] <- totals[lane] + weights[(lane / RUNS) * width + feature] * inputs[(lane % RUNS) * width + feature]

def twelve_lanes(weights: view[f32], inputs: view[f32], width: usize) -> f32:
    totals: f32[12] = sums[12](weights, inputs, zeroed, width)
    totals[0] + totals[11]

export fn twelve(weights: view[f32], inputs: view[f32], width: usize) -> f32 = twelve_lanes
'''

with tempfile.TemporaryDirectory(prefix='private-array-unroll-') as temporary:
    source = Path(temporary) / 'lanes.elisa'
    output = Path(temporary) / 'lanes.ll'
    source.write_text(SOURCE)
    run = subprocess.run([str(COMPILER), '-O2', '-emit', 'llvm', '-o', str(output), str(source)],
                         capture_output=True, text=True, check=True, timeout=120)
    compiled = output.read_text()
assert 'not unrolled' not in run.stderr, run.stderr
assert 'alloca [12 x float]' not in compiled, compiled
assert re.search(r'<\d+ x float>', compiled), compiled
print('PASS compiled twelve lanes')
