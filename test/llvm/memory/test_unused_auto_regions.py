#!/usr/bin/env python3
"""Check the unused auto region removal against its shapes and on a compiled function.

A region marked `elisa.auto.region` that its function only zeroes, whole or by field,
and releases with `arena_free` is removed with those stores and releases. A region
handed to a function of the module that ignores the parameter, itself or through others
that do, is removed too. A region that is passed anywhere else, given a nonzero field,
unmarked, or in a module with debug information stays.
"""
import re
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from elisa_llvm_pass import COMPILER, run_pass


def module(body='', marker=', !elisa.auto.region !0', strategy='0', debug='', functions=''):
    return f'''target triple = "x86_64-unknown-linux-gnu"
declare void @arena_free(ptr)
declare ptr @arena_alloc(ptr, i64)
declare void @keep(ptr)
{functions}
define i64 @helper(i64 %x, i1 %early) {{
entry:
  %region = alloca {{ ptr, ptr, i64, i64 }}, align 8{marker}
  store {{ ptr, ptr, i64, i64 }} zeroinitializer, ptr %region, align 8
  %strategy = getelementptr inbounds nuw {{ ptr, ptr, i64, i64 }}, ptr %region, i32 0, i32 3
  store i64 {strategy}, ptr %strategy, align 8
{body}  br i1 %early, label %first, label %second
first:
  call void @arena_free(ptr %region)
  ret i64 %x
second:
  call void @arena_free(ptr %region)
  ret i64 0
}}
!0 = !{{!"elisa.auto.region"}}
{debug}'''


DEBUG = '''!llvm.dbg.cu = !{!1}
!llvm.module.flags = !{!3}
!1 = distinct !DICompileUnit(language: DW_LANG_C99, file: !2, emissionKind: FullDebug)
!2 = !DIFile(filename: "helper.elisa", directory: "/")
!3 = !{i32 2, !"Debug Info Version", i32 3}
'''

CALLED = '  %found = call i64 @called(i64 %x, ptr %region)\n'


def called(body, linkage='internal '):
    return f'define {linkage}i64 @called(i64 %x, ptr %region) {{\n{body}  ret i64 %x\n}}\n'


def cycle(body):
    return called('  %a = call i64 @back(i64 %x, ptr %region)\n') + (
        f'define internal i64 @back(i64 %x, ptr %region) {{\n{body}'
        '  %b = call i64 @called(i64 %x, ptr %region)\n  ret i64 %b\n}\n')


CASES = {
    'handed to one that ignores it': (module(body=CALLED, functions=called('')), 1),
    'handed on in a cycle': (module(body=CALLED, functions=cycle('')), 1),
    'kept in a cycle': (module(body=CALLED, functions=cycle('  call void @keep(ptr %region)\n')), 0),
    'handed to one that keeps it': (module(body=CALLED, functions=called('  call void @keep(ptr %region)\n')), 0),
    'handed to one others may replace': (module(body=CALLED, functions=called('', linkage='weak ')), 0),
    'unused': (module(), 1),
    'allocates': (module(body='  %block = call ptr @arena_alloc(ptr %region, i64 8)\n'), 0),
    'passed on': (module(body='  call void @keep(ptr %region)\n'), 0),
    'nonzero field': (module(strategy='2'), 0),
    'unmarked': (module(marker=''), 0),
    'debug information': (module(debug=DEBUG), 0),
}

# A region code generation only suspected a need of goes in every build, so that the runtime's
# region release, compiled in with debug information, never releases one of its own.
TENTATIVE = ', !elisa.auto.region !0, !elisa.tentative.region !0'
TENTATIVE_CASES = {
    'tentative with debug information': (module(marker=TENTATIVE, debug=DEBUG), 1),
    'tentative that allocates': (module(body='  call void @keep(ptr %region)\n', marker=TENTATIVE), 0),
    'not tentative': (module(), 0),
}

for pass_name, cases in (('unused-auto-regions', CASES), ('tentative-auto-regions', TENTATIVE_CASES)):
    for name, (ir, want) in cases.items():
        got, result = run_pass(pass_name, ir)
        assert got == want, (name, got, result)
        assert ('@arena_free(ptr %region)' not in result) == bool(want), (name, result)
        print('PASS', name)

# Compiled: the helper keeps its growable list in a stack block region of its own, so its
# auto region holds nothing and only the block region's release is left. The elements are
# i32: a short list of i64 gets a plain stack buffer instead, and names the auto region as the
# place to grow in.
SOURCE = '''def buffer(x: i64) -> i64:
    can Memory.Allocate, Abort.Panic:
        values: darray[i32] = [x.i32(), 7]
        values[1].i64()

export fn buffer_value(x: i64) -> i64 = buffer
'''


def releases(level):
    with tempfile.TemporaryDirectory(prefix='unused-auto-regions-') as temporary:
        source = Path(temporary) / 'buffer.elisa'
        output = Path(temporary) / 'buffer.ll'
        source.write_text(SOURCE)
        subprocess.run([str(COMPILER), level, '-emit', 'llvm', '-o', str(output), str(source)],
                       capture_output=True, text=True, check=True, timeout=120)
        return len(re.findall(r'call void @arena_free\(', output.read_text()))


unoptimized, optimized = releases('-O0'), releases('-O2')
assert unoptimized == 2 and optimized == 1, (unoptimized, optimized)
print('PASS compiled helper')
