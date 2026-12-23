# Refinements and contracts

## Contracts

Contracts are statements at the top of a function body:

```elisa
def half(x: i64) -> i64:
    requires x > 1
    ensure result > 0
    return x / 2
```

- `requires` is checked at every call site. A call that provably breaks it (`half(1)`) is an
  error, with no flag needed.
- A call answers for the contract of the function it runs. A function of the same name in another
  module, private or not, neither adds a contract to the call nor takes one away, and what it
  promises proves nothing about the call.
- `ensure` states a fact about `result`. Proving it needs the SMT tier.
- `assert` adds a fact inside the body.

A contract is checked while the program runs in a build without optimization (`-O0`), where a
broken one stops the program. An optimized build (`-O1` and above) leaves out `requires`,
`ensure` and `assert`, so do not use them to check input. The compiler warns when an assertion
contains a call that changes something: make the call first and assert on its result.

One part of a contract stays in every build: a test that the compiler relies on afterwards. After
`requires box != null`, `box.field` is read without a further check, so the test for `null` is
kept, also as a part of a longer condition. Of `requires box != null and count > 0` an optimized
build checks `box != null` and leaves out `count > 0`. Bounds checks are no part of a contract:
`requires place < cells.len` does not remove the check of `cells[place]`.

The SMT tier is opt-in: set `ELISA_STAGE1_SMT=1`, or put `# smt` on the file's first line. It
proves more (`ensure` goals, relations between parameters), so some code that warns without
it is clean with it.

## Refinement types

`T is Law[args]` is `T` restricted to values that satisfy a law:

```elisa
law InRange(self: i64, low: i64, high: i64) = self >= low and self <= high

type ExitStatus = i64 is InRange[0, 255]
```

The law must be in scope: declared in the file or brought in by an `include` of the standard
library. A predicate with no law is rejected ("refinement predicate "InRange" is not a law"),
including inside a `type` alias. A name with no law body cannot be checked, so it is never
silently accepted.

A refinement applies to parameters, returns, struct fields, locals and aliases. A
module-qualified alias (`-> Cli::ExitStatus`) is checked like a bare one.

## Moving between `T` and `T is P`

- **Refined to plain:** always allowed. `s: i64 = status()` needs no check.
- **Plain to refined:** the value must be proven. Either of these works:
  - A literal that satisfies the law.
  - A guard that establishes it: `if v >= 0 and v <= 255: return v`.
- **Proven wrong:** a literal outside the law, such as `return 300` into `InRange[0, 255]`, is
  an error.
- **Not proven:** an unguarded value, such as `return v`, gets "could not be proven statically".
  It falls back to a runtime check.

Under SMT, a `requires` that mentions the value can supply the proof.

## Fields that name earlier fields

A field refinement may name another integer field of the same struct:

```elisa
error Failure:
    Empty

struct Range:
    first: mutable i64
    limit: mutable i64 where limit > first

def make(first: i64, limit: i64) -> Range error[Failure]:
    raise Failure.Empty if limit <= first
    return Range{first: first, limit: limit}
```

- Every write that can change the relation is proved: a construction, a record update
  (`range{first = 0}`), a store (`range.first <- x`) and a parallel store. A store to `first`
  re-proves `limit`, which depends on it.
- The proof substitutes the values the fields will hold and uses the facts on the path: a
  `raise ... if` or `return ... if` guard, an `if` condition (and its negation in `else`), a
  `requires`, an `assert` and constants. A call or a write to a named value drops the facts.
- A compound write (`range.first += 1`) to a field that another field's refinement names is
  never proved.
- Only integer fields take part: the complement of a float comparison does not hold for NaN.
- A read of a refined field brings no fact, as for single-field refinements: a mutable reference
  into the field can write it without the check. State the relation with `requires` where it
  is needed.

Regression fixture: `test/parity/contracts_and_proofs/contracts_and_refinements/relational_field_refinement_smoke.sh`.

Regression fixture: `test/parity/contracts_and_proofs/contracts_and_refinements/refinement_gaps_smoke.sh`.
