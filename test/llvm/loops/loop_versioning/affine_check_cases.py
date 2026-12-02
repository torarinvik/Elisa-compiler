"""IR shapes for the affine check versioning, shared by its test.

`affine-check-versioning` gives a loop whose bounds checks compare affine recurrences of
it with invariant bounds a fast copy without those checks, behind one test on entry, and
keeps the checked loop as it was for every other entry. Each case is a loop as the O2
pipeline leaves it; EXPECTED says whether the pass versions it (its change count) and
how many trapping checks each copy is left with: (count, fast copy, checked copy).
FAST_ONLY names the cases whose entry test always passes, so no checked copy is left.
"""
TRIPLE = 'x86_64-unknown-linux-gnu'
DECLARATIONS = '''
declare void @llvm.trap()
declare i64 @llvm.umin.i64(i64, i64)
declare i64 @llvm.umax.i64(i64, i64)
declare { i64, i1 } @llvm.smul.with.overflow.i64(i64, i64)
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

# Sixty-four lanes of four runs of sixteen: lane k goes to `(k >> 4) * stride + (k & 15)`,
# the multiply checked for signed overflow. Neither the index nor the multiply is affine
# in k; their ranges over the lanes are.
LANES = module('''define void @lanes(ptr %data, i64 %len, i64 %stride) {
entry:
  br label %body
body:
  %lane = phi i64 [ 0, %entry ], [ %lane.next, %continue ]
  %run = lshr i64 %lane, 4
  %scaled = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %run, i64 %stride)
  %overflow = extractvalue { i64, i1 } %scaled, 1
  br i1 %overflow, label %trap, label %fits
fits:
  %offset = extractvalue { i64, i1 } %scaled, 0
  %column = and i64 %lane, 15
  %index = or i64 %offset, %column
  %inside = icmp ult i64 %index, %len
  br i1 %inside, label %continue, label %trap
continue:
  %address = getelementptr float, ptr %data, i64 %index
  store float 1.0, ptr %address
  %lane.next = add nuw nsw i64 %lane, 1
  %more = icmp ult i64 %lane.next, 64
  br i1 %more, label %body, label %exit
exit:
  ret void
trap:
  call void @llvm.trap()
  unreachable
}
''')

# A signed index check: the index may be neither negative nor past the length.
SIGNED = varied(STRIDED, ('%inside = icmp ult i64 %index, %len',
                          '%nonnegative = icmp sgt i64 %index, -1\n  %below = icmp ult i64 %index, %len\n'
                          '  %inside = and i1 %nonnegative, %below'))

# Two checked loops in a row, each reading data[k] for k below n: the second is versioned
# too, however large the first one's entry test.
TWO_LOOPS = module('''define void @two_loops(ptr %data, i64 %len, i64 %n) {
entry:
  %empty = icmp eq i64 %n, 0
  br i1 %empty, label %exit, label %first
first:
  %i = phi i64 [ 0, %entry ], [ %i.next, %first.continue ]
  %first.inside = icmp ult i64 %i, %len
  br i1 %first.inside, label %first.continue, label %trap
first.continue:
  %first.address = getelementptr i32, ptr %data, i64 %i
  store i32 1, ptr %first.address
  %i.next = add nuw i64 %i, 1
  %first.more = icmp ult i64 %i.next, %n
  br i1 %first.more, label %first, label %between
between:
  br label %second
second:
  %j = phi i64 [ 0, %between ], [ %j.next, %second.continue ]
  %second.inside = icmp ult i64 %j, %len
  br i1 %second.inside, label %second.continue, label %trap
second.continue:
  %second.address = getelementptr i32, ptr %data, i64 %j
  store i32 2, ptr %second.address
  %j.next = add nuw i64 %j, 1
  %second.more = icmp ult i64 %j.next, %n
  br i1 %second.more, label %second, label %exit
exit:
  ret void
trap:
  call void @llvm.trap()
  unreachable
}
''')

# Ones written to data[k] for k below n, each index checked against the length and, after
# the store, the overflow bit of twice the stride, computed before the loop: one test on
# entry settles both.
INVARIANT = module('''define void @invariant(ptr %data, i64 %len, i64 %stride, i64 %n) {
entry:
  %empty = icmp eq i64 %n, 0
  br i1 %empty, label %exit, label %preheader
preheader:
  %doubled = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 2, i64 %stride)
  %overflow = extractvalue { i64, i1 } %doubled, 1
  br label %body
body:
  %k = phi i64 [ 0, %preheader ], [ %k.next, %continue ]
  %inside = icmp ult i64 %k, %len
  br i1 %inside, label %fits, label %trap
fits:
  %address = getelementptr float, ptr %data, i64 %k
  store float 1.0, ptr %address
  br i1 %overflow, label %trap, label %continue
continue:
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

# Eight iterations of a loop whose header traps when its counter meets 1000, as a bounds
# check against a long buffer is rewritten, and which then checks the counter below sixteen.
# The second check runs on no iteration the latch does not allow, the eighth at most, not on
# every one the header does.
SHORT_LATCH = module('''define void @short_latch(ptr %data) {
entry:
  br label %body
body:
  %k = phi i64 [ 0, %entry ], [ %k.next, %continue ]
  %meets = icmp eq i64 %k, 1000
  br i1 %meets, label %trap, label %fits
fits:
  %inside = icmp ult i64 %k, 16
  br i1 %inside, label %continue, label %trap
continue:
  %address = getelementptr i32, ptr %data, i64 %k
  store i32 7, ptr %address
  %k.next = add nuw i64 %k, 1
  %more = icmp ult i64 %k.next, 8
  br i1 %more, label %body, label %exit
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
    # An index that falls by one each iteration is no affine fact, but its range from
    # `start - (n - 1)` to `start` is.
    'decreasing': varied(STRIDED, ('%scaled = mul i64 %k, %stride\n  %index = add i64 %scaled, %start',
                                   '%index = sub i64 %start, %k')),
    # The square of the counter is not an affine recurrence, but its range is.
    'squared': varied(STRIDED, ('%scaled = mul i64 %k, %stride', '%scaled = mul i64 %k, %k')),
    # A loop that calls a convergent function may not be copied.
    'convergent call': varied(STRIDED, ('  store float %doubled, ptr %address\n',
                                        '  store float %doubled, ptr %address\n  call void @opaque()\n')),
    # A check against a bound the loop changes, from zero up, is not decided.
    'lanes': LANES,
    'two loops': TWO_LOOPS,
    # A check rewritten to trap where the counter meets the length.
    'meeting counter': varied(STRIDED, ('%scaled = mul i64 %k, %stride\n  %index = add i64 %scaled, %start\n'
                                        '  %inside = icmp ult i64 %index, %len\n  br i1 %inside, label %continue, label %trap',
                                        '%index = add i64 %k, 0\n  %meets = icmp eq i64 %k, %len\n'
                                        '  br i1 %meets, label %trap, label %continue')),
    'signed index': SIGNED,
    # A loaded index masked below sixteen needs only that sixteen fit.
    'masked load': varied(STRIDED, ('%scaled = mul i64 %k, %stride\n  %index = add i64 %scaled, %start',
                                    '%slot = getelementptr i64, ptr %data, i64 %k\n  %raw = load i64, ptr %slot\n'
                                    '  %index = and i64 %raw, 15')),
    # A loaded index has no range: no copy.
    'loaded index': varied(STRIDED, ('%scaled = mul i64 %k, %stride\n  %index = add i64 %scaled, %start',
                                     '%slot = getelementptr i64, ptr %data, i64 %k\n  %index = load i64, ptr %slot')),
    'invariant overflow': INVARIANT,
    'short latch': SHORT_LATCH,
    # A check on an argument, passing when it is true, is the loop's only check: the checked
    # copy runs only when it fails, so it stores once and traps.
    'invariant argument': varied(INVARIANT, ('%inside = icmp ult i64 %k, %len\n  br i1 %inside, label %fits, label %trap', 'br label %fits'),
                                 ('i64 %n)', 'i64 %n, i1 %ready)'),
                                 ('br i1 %overflow, label %trap, label %continue', 'br i1 %ready, label %continue, label %trap')),
    'varying bound': varied(STRIDED, ('%inside = icmp ult i64 %index, %len', '%inside = icmp ult i64 %index, %k.bound'),
                            ('%scaled = mul i64 %k, %stride', '%scaled = mul i64 %k, %stride\n  %k.bound = mul i64 %k, %k')),
}

EXPECTED = {
    'strided': (1, 0, 1),
    'slice': (1, 0, 1),
    'header exit': (1, 0, 1),
    'decreasing': (1, 0, 1),
    'squared': (1, 0, 1),
    'convergent call': (0, 1, 0),
    'varying bound': (0, 1, 0),
    'lanes': (1, 0, 2),
    'two loops': (1, 0, 2),
    'meeting counter': (1, 0, 1),
    'signed index': (1, 0, 1),
    'masked load': (1, 0, 1),
    'loaded index': (0, 1, 0),
    'invariant overflow': (1, 0, 2),
    'short latch': (1, 0, 0),
    'invariant argument': (1, 0, 0),
}

FAST_ONLY = {'short latch'}
