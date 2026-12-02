#!/usr/bin/env python3
"""Check the affine check versioning against its shapes.

Each case (affine_check_cases.py) runs through `elisac llvm-pass affine-check-versioning`.
What is checked is its change count and how many branches to a block that only traps
are left in the fast copy (blocks without the `.checked` suffix) and in the checked copy:
a versioned loop keeps its checks in the checked copy only. A case in FAST_ONLY must be
left with no checked copy at all.
"""
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1]))
sys.path.insert(0, str(HERE))
from affine_check_cases import CASES, EXPECTED, FAST_ONLY
from elisa_llvm_pass import run_pass

PASS = 'affine-check-versioning'
LABEL = re.compile(r'^([-\w.$]+):')
BRANCH = re.compile(r'br i1 [^,]+, label %([-\w.$]+), label %([-\w.$]+)')


def blocks(module):
    """Each block's label and its lines, in order."""
    found, label = [], None
    for line in module.splitlines():
        match = LABEL.match(line)
        if match:
            label = match.group(1)
            found.append((label, []))
        elif line.startswith('}'):
            label = None
        elif label is not None and line.strip():
            found[-1][1].append(line.strip())
    return found


def trapping_checks(module):
    """The branches to a block that only traps, in the fast copy and in the checked copy."""
    listed = blocks(module)
    traps = {label for label, lines in listed if [line.split(' ;')[0] for line in lines]
             in (['call void @llvm.trap()', 'unreachable'], ['tail call void @llvm.trap()', 'unreachable'])}
    # A loop's own exit that only branches on to a shared trap traps too.
    traps |= {label for label, lines in listed
              if len(lines) == 1 and lines[0].split(' ;')[0] in {f'br label %{trap}' for trap in traps}}
    fast = checked = 0
    for label, lines in listed:
        for line in lines:
            match = BRANCH.search(line)
            if match and (match.group(1) in traps) != (match.group(2) in traps):
                if label.endswith('.checked') or '.checked' in label:
                    checked += 1
                else:
                    fast += 1
    return fast, checked


failures = 0
for name, source in CASES.items():
    count, module = run_pass(PASS, source)
    got = (count, *trapping_checks(module))
    if name in FAST_ONLY and any('.checked' in label for label, _ in blocks(module)):
        failures += 1
        print('FAIL', name, 'kept a checked copy')
        print(module)
    elif got == EXPECTED[name]:
        print('PASS', name)
    else:
        failures += 1
        print('FAIL', name, 'got', got, 'want', EXPECTED[name])
        print(module)
assert failures == 0, f'{failures} affine-check cases differ'
