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

While the program runs, `requires` is checked at every optimization level. A caller that breaks
it, in Elisa, C or Python, stops the program with "precondition failed" and the place of the
clause.

`assert` and `ensure` are checked in a build without optimization (`-O0`). An optimized build
(`-O1` and above) leaves them out, unless `ELISACORE_FORCE_CONTRACTS=1` is set while compiling, so
do not use them to check input. The compiler warns when an assertion contains a call that changes
something: make the call first and assert on its result.

One part of an `assert` stays in every build: a test that the compiler relies on afterwards. After
`assert box != null`, `box.field` is read without a further check, so the test for `null` is kept,
also as a part of a longer condition. Of `assert box != null and count > 0` an optimized build
checks `box != null` and leaves out `count > 0`.

Some contracts are only there for proofs and are never computed: those of a `lemma` or a `ghost`
function, and a clause that calls a ghost function. Neither are the contracts of a GPU kernel in an
optimized build, since a kernel cannot stop the program with a message.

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

## Difference from stage0

stage0 checks a `requires` while the program runs only at `-O0`. It leaves it out above that, like
`assert` and `ensure`:

```elisa
def share(total: i64, parts: i64) -> i64:
    requires parts > 0
    total / parts

export fn share_of(total: i64, parts: i64) -> i64 = share
```

`share_of(6, -2)` called from C stops the program in every build of stage1. A build of stage0 with
`-O2` returns -3.
