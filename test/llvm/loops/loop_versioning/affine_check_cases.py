"""IR shapes for the affine check versioning, shared by its test.

`affine-check-versioning` gives a loop whose bounds checks compare affine recurrences of
it with invariant bounds a fast copy without those checks, behind one test on entry, and
keeps the checked loop as it was for every other entry. Each case is a loop as the O2
pipeline leaves it; EXPECTED says whether the pass versions it (its change count) and
how many trapping checks each copy is left with: (count, fast copy, checked copy).
"""
TRIPLE = 'x86_64-unknown-linux-gnu'
DECLARATIONS = '''
declare void @llvm.trap()
declare i64 @llvm.umin.i64(i64, i64)
declare i64 @llvm.umax.i64(i64, i64)
declare void @opaque() convergent
'''


def module(body):
    """BODY as a module for the test triple, with the intrinsics declared."""
    return f'target triple = "{TRIPLE}"\n' + DECLARATIONS + body


def varied(text, *replacements):
    """TEXT with each (old, new) replacement made everywhere."""
    for old, new in replacements:
        assert old in text, old
        text = text.replace(old, new)
    return text


# A rotated loop doubling `data[start + k * stride]` for k below n, each index checked
# against the length.
STRIDED = module('''define void @strided(ptr %data, i64 %len, i64 %start, i64 %stride, i64 %n) {
entry:
  %empty = icmp eq i64 %n, 0
  br i1 %empty, label %exit, label %body
body:
  %k = phi i64 [ 0, %entry ], [ %k.next, %continue ]
  %scaled = mul i64 %k, %stride
  %index = add i64 %scaled, %start
  %inside = icmp ult i64 %index, %len
  br i1 %inside, label %continue, label %trap
continue:
  %address = getelementptr float, ptr %data, i64 %index
  %value = load float, ptr %address
  %doubled = fadd float %value, %value
  store float %doubled, ptr %address
  %k.next = add nuw i64 %k, 1
  %more = icmp ult i64 %k.next, %n
  br i1 %more, label %body, label %exit
exit:
  ret void
trap:
  call void @llvm.trap()
  unreachable
}
''')

# The sum of the last of sixteen floats of each row's slice `rows[offset:offset + 16]`:
# the slice clamps both ends to the length, and reading its sixteenth element checks its
# count. With the ends kept, the count is sixteen and the check passes.
SLICE = module('''define float @slice(ptr %rows, i64 %len, i64 %start, i64 %stride, i64 %n) {
entry:
  %empty = icmp eq i64 %n, 0
  br i1 %empty, label %exit, label %body
body:
  %k = phi i64 [ 0, %entry ], [ %k.next, %continue ]
  %sum = phi float [ 0.0, %entry ], [ %sum.next, %continue ]
  %scaled = mul i64 %k, %stride
  %offset = add i64 %scaled, %start
  %end = add i64 %offset, 16
  %low = call i64 @llvm.umin.i64(i64 %offset, i64 %len)
  %high = call i64 @llvm.umin.i64(i64 %end, i64 %len)
  %top = call i64 @llvm.umax.i64(i64 %high, i64 %low)
  %count = sub i64 %top, %low
  %short = icmp ult i64 %count, 16
  br i1 %short, label %trap, label %continue
continue:
  %first = getelementptr float, ptr %rows, i64 %low
  %address = getelementptr float, ptr %first, i64 15
  %value = load float, ptr %address
  %sum.next = fadd float %sum, %value
  %k.next = add nuw i64 %k, 1
  %more = icmp ult i64 %k.next, %n
  br i1 %more, label %body, label %exit
exit:
  %result = phi float [ 0.0, %entry ], [ %sum.next, %continue ]
  ret float %result
trap:
  call void @llvm.trap()
  unreachable
}
''')

# A loop whose exit test sits in its header: the check runs on one iteration fewer than
# the header does, so the fast copy needs `n <= len`, not `n < len`.
HEADER_EXIT = module('''define void @header_exit(ptr %data, i64 %len, i64 %n) {
entry:
  br label %header
header:
  %k = phi i64 [ 0, %entry ], [ %k.next, %latch ]
  %more = icmp ult i64 %k, %n
  br i1 %more, label %body, label %exit
body:
  %inside = icmp ult i64 %k, %len
  br i1 %inside, label %latch, label %trap
latch:
  %address = getelementptr i32, ptr %data, i64 %k
  store i32 7, ptr %address
  %k.next = add i64 %k, 1
  br label %header
exit:
  ret void
trap:
  call void @llvm.trap()
  unreachable
}
''')

CASES = {
    'strided': STRIDED,
    'slice': SLICE,
    'header exit': HEADER_EXIT,
    # An index that falls by one each iteration has a negative step: no copy.
    'decreasing': varied(STRIDED, ('%scaled = mul i64 %k, %stride\n  %index = add i64 %scaled, %start',
                                   '%index = sub i64 %start, %k')),
    # The square of the counter is not an affine recurrence: no copy.
    'squared': varied(STRIDED, ('%scaled = mul i64 %k, %stride', '%scaled = mul i64 %k, %k')),
    # A loop that calls a convergent function may not be copied.
    'convergent call': varied(STRIDED, ('  store float %doubled, ptr %address\n',
                                        '  store float %doubled, ptr %address\n  call void @opaque()\n')),
    # A check against a bound the loop changes is not decided.
    'varying bound': varied(STRIDED, ('%inside = icmp ult i64 %index, %len', '%inside = icmp ult i64 %index, %k.bound'),
                            ('%scaled = mul i64 %k, %stride', '%scaled = mul i64 %k, %stride\n  %k.bound = mul i64 %k, %k')),
}

EXPECTED = {
    'strided': (1, 0, 1),
    'slice': (1, 0, 1),
    'header exit': (1, 0, 1),
    'decreasing': (0, 1, 0),
    'squared': (0, 1, 0),
    'convergent call': (0, 1, 0),
    'varying bound': (0, 1, 0),
}
