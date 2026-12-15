#!/usr/bin/env bash
# Behavioral smoke for call argument count checks — ArityMismatch diagnostic.
# A direct call `f(...)` to a uniquely-named function must match that function's
# declared arity (parameter count range). Too few or too many arguments are flagged;
# overloaded names with different arities remain silent (ambiguous). 0 FP across the
# frontend + stdlib.
set -uo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ELISA_CORE="${ELISA_CORE:-$REPO_ROOT/../../Go projects/Elisa-core}"
source "$REPO_ROOT/test/parity/shared/resolve_elisac.sh"
source "$REPO_ROOT/test/parity/shared/build_parse_report.sh"
source "$REPO_ROOT/test/parity/shared/source_reports.sh"
fail() { echo "call-arity smoke FAIL: $1" >&2; exit 1; }

# 1. Too few arguments (no defaults): `f()` with `def f(n: i64)` MUST be flagged.
out=$(printf 'def f(n: i64) -> i64:\n    return n\n\ndef g() -> i64:\n    return f()\n' | "$RPT")
grep -q "expects 1 arguments, got 0\|wrong number of arguments" <<< "$out" || fail "missing-required-arg not flagged: $out"

# 2. Too many arguments: `f(1, 2)` with `def f(n: i64)` MUST be flagged.
out=$(printf 'def f(n: i64) -> i64:\n    return n\n\ndef g() -> i64:\n    return f(1, 2)\n' | "$RPT")
grep -q "expects 1 arguments, got 2\|wrong number of arguments" <<< "$out" || fail "extra-arg not flagged: $out"

# 3. Correct argument count must NOT be flagged.
out=$(printf 'def f(n: i64) -> i64:\n    return n\n\ndef g() -> i64:\n    return f(1)\n' | "$RPT")
grep -q "expects.*arguments, got" <<< "$out" && fail "false positive on correct arity: $out"

source "$REPO_ROOT/test/parity/ownership_and_borrowing/protocols/dynamic_protocol_cases.sh"
source "$REPO_ROOT/test/parity/generics/fresh_argument_cases.sh"

# 4. Defaulted trailing parameters may be omitted.
out=$(printf 'def add(x: i64, y: i64 = 7) -> i64:\n    return x + y\n\ndef g() -> i64:\n    return add(5)\n' | "$RPT")
grep -q "expects.*arguments, got" <<< "$out" && fail "false positive on defaulted trailing parameter: $out"

# 5. Required parameters before defaults are still required.
out=$(printf 'def add(x: i64, y: i64 = 7) -> i64:\n    return x + y\n\ndef g() -> i64:\n    return add()\n' | "$RPT")
# stage0 counts every parameter, defaulted ones included.
grep -q 'function "add" expects 2 arguments, got 0' <<< "$out" || fail "missing required arg before default not flagged: $out"

# 5b. A qualified call into a module is arity-checked too, spelled with the dotted path as
# stage0 does. Unchecked, `Hub::count(true, true, true)` reached the backend and was declined.
out=$(printf 'module Hub:\n    def count(a: bool = true, b: bool = true) -> i64:\n        1 if a and b else 0\n\ndef g() -> i64:\n    Hub::count(true, true, true)\n' | "$RPT")
grep -q 'function "Hub.count" expects 2 arguments, got 3' <<< "$out" || fail "qualified extra argument not flagged: $out"
out=$(printf 'module Outer:\n    module Hub:\n        def count(a: bool) -> i64:\n            1 if a else 0\n\ndef g() -> i64:\n    Outer::Hub::count(true, true)\n' | "$RPT")
grep -q 'function "Outer.Hub.count" expects 1 arguments, got 2' <<< "$out" || fail "nested qualified extra argument not flagged: $out"
out=$(printf 'module Hub:\n    def count(a: bool = true, b: bool = true) -> i64:\n        1 if a and b else 0\n\ndef g() -> i64:\n    Hub::count(true)\n' | "$RPT")
grep -q "expects.*arguments, got" <<< "$out" && fail "false positive on a qualified defaulted call: $out"

# 6. Required parameters after defaulted parameters are rejected.
out=$(printf 'def bad(x: i64 = 1, y: i64) -> i64:\n    return x + y\n' | "$RPT")
grep -q "must declare a default because it follows a defaulted parameter" <<< "$out" || fail "non-trailing default parameter not flagged: $out"

# 7. Named arguments may reorder parameters and omit defaulted parameters.
out=$(printf 'def sum3(x: i64, y: i64 = 1, z: i64 = 2) -> i64:\n    return x + y + z\n\ndef g() -> i64:\n    return sum3(z: 9, x: 5)\n' | "$RPT")
grep -q "missing argument\|has no parameter\|specified more than once\|positional arguments after named" <<< "$out" && fail "false positive on valid named/default call: $out"

# 8. Named calls must still provide every required parameter.
out=$(printf 'def sum3(x: i64, y: i64 = 1, z: i64 = 2) -> i64:\n    return x + y + z\n\ndef g() -> i64:\n    return sum3(z: 9)\n' | "$RPT")
grep -q "missing argument for parameter \"x\"" <<< "$out" || fail "missing required named arg not flagged: $out"

# 9. Unknown named parameters are rejected.
out=$(printf 'def f(x: i64) -> i64:\n    return x\n\ndef g() -> i64:\n    return f(y: 1)\n' | "$RPT")
grep -q "has no parameter \"y\"" <<< "$out" || fail "unknown named arg not flagged: $out"

# 10. A parameter may not be specified twice.
out=$(printf 'def f(x: i64, y: i64) -> i64:\n    return x + y\n\ndef g() -> i64:\n    return f(1, x: 2)\n' | "$RPT")
grep -q "parameter \"x\" is specified more than once" <<< "$out" || fail "duplicate named arg not flagged: $out"

# 11. Positional arguments may not follow named arguments.
out=$(printf 'def f(x: i64, y: i64) -> i64:\n    return x + y\n\ndef g() -> i64:\n    return f(x: 1, 2)\n' | "$RPT")
grep -q "cannot use positional arguments after named arguments" <<< "$out" || fail "positional after named not flagged: $out"

# 12. Overloaded function names with different arities are ambiguous (no error expected).
out=$(printf 'def f(n: i64) -> i64:\n    return n\n\ndef f(s: sview) -> i64:\n    return 0\n\ndef g() -> i64:\n    return f()\n' | "$RPT")
grep -q "expects.*arguments, got" <<< "$out" && fail "false positive on overload ambiguity: $out"

# 13. Extern function signatures retain arity too (stage0 semantic parity).
out=$(printf 'extern alloc(size: usize) -> int\n\ndef g() -> int:\n    return alloc()\n' | "$RPT")
grep -q "function \"alloc\" expects 1 arguments, got 0\|wrong number of arguments" <<< "$out" || fail "extern missing-required-arg not flagged: $out"

# 14. REGRESSION: a function named `get` must be CALLABLE. `get` is contextual (`get EXPR
# else …`), and the expression head used to route on the name alone, with no lookahead —
# so `get(1, 2, 3)` consumed the `get` and parsed `(1, 2, 3)` as the guarded expression.
# The call node VANISHED, which is why this is an arity test: the residue is a well-formed
# expression, so nothing errored — stage1 silently reported "variable expects i64, got
# tuple" where stage0 reports an arity mismatch. The gate mirrors stage0
# (parser_expr_parsepostfix…go: `Text == "get" && tokens[pos+1].Kind == TOKEN_IDENT`).
out=$(printf 'def get(n: i64) -> i64:\n    return n\n\ndef g() -> i64:\n    return get(1, 2, 3)\n' | "$RPT")
grep -q "function \"get\" expects 1 arguments, got 3" <<< "$out" || fail "call to a function named \"get\" was not parsed as a call: $out"

# 15. …and the `get EXPR else …` form it is contextual for must still parse.
out=$(printf 'def find(k: i64) -> i64?:\n    return 42 if k > 0 else null\n\ndef g() -> i64:\n    v: i64 = get find(1) else return 0\n    return v\n' | "$RPT")
grep -q "expects.*arguments, got" <<< "$out" && fail "false positive on the get-else form: $out"

# 16. A forwarding marker belongs to its exact call, not every call on the same line.
# `inner(..)` is valid; the outer call still has only one argument and must fail arity.
out=$(printf 'def inner(left: i64, right: i64) -> i64:\n    return left + right\n\ndef outer(first: i64, second: i64, third: i64) -> void:\n    return\n\ndef caller(left: i64, right: i64, third: i64) -> void:\n    outer(inner(..))\n' | "$RPT")
grep -q 'function "outer" expects 3 arguments, got 1' <<< "$out" || fail "same-line nested call inherited the inner forwarding marker: $out"

# 17. 0 FP across frontend + stdlib.
t=$(source_report_count "expects.*arguments, got")
[ "$t" -eq 0 ] || fail "$t call-arity false positives across frontend+stdlib"

echo "call-arity smoke OK: flags mismatched argument counts, honors defaulted/named arity, rejects non-trailing defaults, silent on correct/overloaded calls, 0 FP across frontend+stdlib"
