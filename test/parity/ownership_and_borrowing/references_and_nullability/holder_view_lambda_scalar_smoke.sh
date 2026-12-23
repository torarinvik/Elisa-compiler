#!/usr/bin/env bash
# A lambda's parameters have the types that its context gives them, and its body is checked with
# them: `+` joins numbers, also through references, but not views. Each case expects the answer
# of Stage0, None for a program without an error.
set -euo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
python3 - "$RPT" <<'PY'
import subprocess
import sys

reporter = sys.argv[1]
cases = (
    ("generic scalar callback", '''struct Holder:
    value: sview
def apply[T](seed: T, g: fn(T, T) -> T) -> T:
    return g(seed, seed)
def f() -> i64:
    return apply(0, fn(a, b) => a + b)
''', None),
    ("generic reference callback", '''struct Holder:
    value: sview
def apply[T](seed: T, g: fn(T, T) -> T) -> T:
    return g(seed, seed)
def f(seed: sview) -> void:
    apply(seed, fn(a, b) => a + b)
''', 'operator requires numeric operands'),
    ("conflicting generic arguments", '''struct Holder:
    value: sview
def apply[T](first: T, second: T, g: fn(T, T) -> T) -> T:
    return g(first, second)
def f(seed: sview) -> void:
    apply(0, seed, fn(a, b) => a + b)
''', 'argument 2 to "apply" expects int, got sview'),
    ("generic bound is not a parameter", '''struct Holder:
    value: sview
struct R:
    value: sview
def apply[T: R](seed: R, g: fn(R, R) -> R) -> R:
    return g(seed, seed)
def f() -> void:
    apply(0, fn(a, b) => a + b)
''', 'argument 1 to "apply" expects R, got int'),
    ("contextual scalars", '''struct Holder:
    value: sview
def apply(g: fn(i64, i64) -> i64) -> i64:
    return g(1, 2)
def f() -> i64:
    return apply(fn(a, b) => a + b)
''', None),
    ("overloaded callback", '''struct Holder:
    value: sview
def apply(g: fn(i64, i64) -> i64) -> void:
    pass
def apply(g: fn(sview, sview) -> sview) -> void:
    pass
def f() -> void:
    apply(fn(a, b) => a + b)
''', None),
    ("named callback argument", '''struct Holder:
    value: sview
def apply(g: fn(i64, i64) -> i64) -> void:
    pass
def f() -> void:
    apply(g: fn(a, b) => a + b)
''', None),
    ("imported callable ambiguity", '''using Other
struct Holder:
    value: sview
def apply(g: fn(i64, i64) -> i64) -> void:
    pass
def f() -> void:
    apply(fn(a, b) => a + b)
''', None),
    ("shadowed callable", '''struct Holder:
    value: sview
def apply(g: fn(i64, i64) -> i64) -> void:
    pass
def f(apply: fn(fn(sview, sview) -> sview) -> void) -> void:
    apply(fn(a, b) => a + b)
''', 'operator requires numeric operands'),
    ("explicit scalars", '''struct Holder:
    value: sview

def f() -> i64:
    add = fn(a: i64, b: i64) => a + b
    return add(1, 2)
''', None),
    ("untyped parameters", '''struct Holder:
    value: sview

def f() -> void:
    add = fn(a, b) => a + b
''', 'lambda parameter "a" requires an explicit type or contextual function type'),
    ("annotated references", '''struct Holder:
    value: sview
def f() -> void:
    add = fn(a: i64&, b: i64&) => a + b
''', None),
    ("shadowed scalar name", '''struct Holder:
    value: sview
struct i64:
    value: sview

def f() -> void:
    add = fn(a: i64, b: i64) => a + b
''', 'duplicate type "i64"'),
)
failures = []
for name, source, expected in cases:
    result = subprocess.run([reporter], input=source, text=True, capture_output=True,
                            timeout=20, check=True)
    if not result.stdout.startswith("P 0\n"):
        failures.append(f"{name}: parse failed:\n{result.stdout}")
    elif expected is None and not result.stdout.startswith("P 0\nD 0\n"):
        failures.append(f"{name}: a sound program is refused:\n{result.stdout}")
    elif expected is not None and expected not in result.stdout:
        failures.append(f"{name}: no error says {expected!r}:\n{result.stdout}")
# Two lambdas on one source line must use their own parameter metadata.
same_line = """struct Holder:
    value: sview

def combine(left: fn(i64, i64) -> i64, right: fn(sview, sview) -> sview) -> void:
    pass

def f() -> void:
    combine(fn(a: i64, b: i64) => a + b, fn(a, b) => a + b)
"""
result = subprocess.run([reporter], input=same_line, text=True, capture_output=True,
                        timeout=20, check=True)
if not result.stdout.startswith("P 0\n") or result.stdout.count("operator requires numeric operands") != 1:
    failures.append("same-line lambda metadata was mixed:\n" + result.stdout)
if failures:
    raise SystemExit("holder view lambda scalar FAIL:\n" + "\n".join(failures))
print(f"holder view lambda scalar precision OK: {len(cases)} cases and same-line isolation")
PY
