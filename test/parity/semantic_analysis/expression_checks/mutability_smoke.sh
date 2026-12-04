#!/usr/bin/env bash
# Behavioral smoke for mutability checking — assignment/compound-assignment to non-mutable
# locals/params (AssignImmutable), and mutating method calls on non-mutable containers.
set -uo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
fail() { echo "mutability smoke FAIL: $1" >&2; exit 1; }

# 1. Compound-assign to immutable local MUST be flagged.
out=$(printf 'def f() -> void:\n    x: i64 = 5\n    x <- 10\n' | "$RPT")
grep -q "cannot assign to immutable" <<< "$out" || fail "compound-assign to immutable local not flagged: $out"

# 2. Regular assignment to immutable local MUST NOT be flagged (it defines a new binding).
out=$(printf 'def f() -> void:\n    x: i64 = 5\n    x = 10\n' | "$RPT")
grep -q "cannot assign" <<< "$out" && fail "false positive on defining assignment: $out"

# 3. Compound-assign to a mutable local must NOT be flagged.
out=$(printf 'def f() -> void:\n    x: mutable i64 = 5\n    x <- 10\n' | "$RPT")
grep -q "cannot assign" <<< "$out" && fail "false positive on mutable local compound-assign: $out"

# 4. push() on immutable container MUST be flagged.
out=$(printf 'def f() -> void:\n    xs: darray[i64] = []\n    xs.push(5)\n' | "$RPT")
grep -q "cannot assign to immutable" <<< "$out" || fail "push on immutable container not flagged: $out"

# 5. push() on mutable container must NOT be flagged.
out=$(printf 'def f() -> void:\n    xs: mutable darray[i64] = []\n    xs.push(5)\n' | "$RPT")
grep -q "cannot assign to immutable" <<< "$out" && fail "false positive on mutable container push: $out"

# 6. pop() on immutable container MUST be flagged.
out=$(printf 'def f() -> void:\n    xs: darray[i64] = [1, 2]\n    xs.pop()\n' | "$RPT")
grep -q "cannot assign to immutable" <<< "$out" || fail "pop on immutable container not flagged: $out"

# 7. clear() on immutable dict MUST be flagged.
out=$(printf 'def f() -> void:\n    d: dict[i64, sview] = {}\n    d.clear()\n' | "$RPT")
grep -q "cannot assign to immutable" <<< "$out" || fail "clear on immutable dict not flagged: $out"

# 8. Non-mutating method (count) on immutable container must NOT be flagged.
out=$(printf 'def f() -> void:\n    xs: darray[i64] = [1, 2]\n    n: i64 = xs.count\n' | "$RPT")
grep -q "cannot assign to immutable" <<< "$out" && fail "false positive on non-mutating count: $out"

# 9. A leading `mutable name:` changes the binding slot, not the reference
# capability. It must permit rebinding a readonly reference value without
# permitting writes through that reference.
out=$(printf 'def f() -> void:\n    x: i64 = 5\n    y: i64 = 7\n    mutable p: i64& = &x\n    p <- &y\n' | "$RPT")
grep -q "readonly ref" <<< "$out" && fail "explicit mutable reference binding was treated as readonly: $out"

# 10. The ordinary immutable binding remains distinct from the mutable
# pointee capability. This is the shape the translator uses for C `T *const`.
out=$(printf 'def f() -> void:\n    x: mutable i64 = 5\n    p: mutable i64& = &x\n    p <- 7\n' | "$RPT")
grep -q "cannot mutate through readonly ref\|cannot assign through readonly ref" <<< "$out" && fail "mutable pointee through an immutable slot was rejected: $out"

# 11. Mutability inside a grouped pointer chain belongs only to that inner
# reference. It must not make the outer readonly pointer slot writable.
out=$(printf 'def f(p: (mutable i64&?) &?, q: mutable i64&?) -> void:\n    p <- q\n' | "$RPT")
grep -q "cannot assign through readonly ref\|cannot mutate through readonly ref" <<< "$out" || fail "inner mutable reference leaked write capability to the readonly outer layer: $out"

echo "mutability smoke OK: binding and per-layer pointee mutability remain independent, 0 FP"
