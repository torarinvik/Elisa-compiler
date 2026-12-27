#!/usr/bin/env python3
"""What follows the parameters of an `export fn` is `[-> T] = impl` and nothing else."""
import os, subprocess, tempfile
from pathlib import Path
ELISAC = os.environ.get('ELISAC') or str(Path(__file__).resolve().parents[4] / 'bin/elisac-stage1')
def build(src):
    with tempfile.TemporaryDirectory(prefix='elisa-export-') as tmp:
        f = Path(tmp) / 'a.elisa'
        f.write_text(src)
        return subprocess.run([ELISAC, '-emit', 'obj', '-o', str(Path(tmp) / 'a.o'), str(f)], capture_output=True, text=True, timeout=60)
IMPL = 'def f(n: i64) -> i64:\n    return n\n\ndef v(n: i64) -> void:\n    pass\n\ndef z() -> i64:\n    return 0\n\n'
p = build(IMPL + 'export fn g(n: i64) i64 = f\n')
if p.returncode == 0 or 'expected =, got' not in p.stderr: raise SystemExit(f'missing arrow accepted: {p.stderr[-300:]}')
for bad, message in (('[> i64 = f', 'expected =, got ['), ('== f', 'expected =, got =='), ('-> i64 ) = f', 'expected =, got )'),
                     ('-> i64 f', 'expected =, got IDENT("f")'), ('-> i64 = 5', 'expected IDENT, got INT("5")'),
                     ('-> i64 = f f', 'expected newline, got IDENT("f")'),
                     ('-> i64 = f(n + 1)', 'an export hands its parameters on as they are'),
                     ('-> i64 = f(n) as i64', 'an export hands its parameters on as they are'),
                     ('-> i64 = f(n, n)', 'an export hands its parameters on as they are')):
    p = build(IMPL + f'export fn g(n: i64) {bad}\n')
    if p.returncode == 0 or message not in p.stderr: raise SystemExit(f'accepted: {bad}: {p.stderr[-300:]}')
for good in ('export fn g(n: i64) -> i64 = f\n', 'export fn g(n: i64) -> i64 = f(n)\n', 'export fn h() -> i64 = z()\n', 'export fn g(n: i64) = v\n'):
    p = build(IMPL + good)
    if p.returncode: raise SystemExit(f'valid export rejected: {good} {p.stderr[-300:]}')
print('export missing arrow: ok')
