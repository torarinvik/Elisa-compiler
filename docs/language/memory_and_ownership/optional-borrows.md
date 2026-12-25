# Optional borrows (`T&?`)

An optional borrow is a reference that may be null. It is a nullable pointer, so it costs
nothing over a plain borrow. Use it for an output a caller may or may not want, instead of a
`bool` flag plus a dummy buffer.

```elisa
def enqueue(value: usize, edges: mutable darray[usize]&?) -> void can[Memory.Allocate]:
    if edges is e:
        e.push(value)

def main() -> i32 can[Memory.Allocate]:
    buffer: mutable darray[usize] = []
    enqueue(3, &buffer)   # records the edge
    enqueue(4, null)      # nothing to record
    0
```

## Spelling

`T&?` is an optional borrow: maybe a reference to a `T`. The suffixes read left to right, so
`mutable darray[usize]&?` is a mutable borrow of a `darray[usize]`, which may be absent.

`T?&` is rejected. Both compilers report:

```text
`?&` is not a type suffix: write `&?` for an optional borrow (`T&?`, a reference that may be null)
```

### A reference to an optional cell: `(T?)&`

Sometimes you want the opposite: a reference that is always there, to a place that holds an
optional value. Write it with parentheses, `(T?)&`. The parentheses make the order explicit:
first `T?`, an optional `T`, then `&`, a borrow of it.

```elisa
struct Ledger:
    count: i64

global mutable ledger: Ledger? = null

def maybe_count(value: Ledger&?) -> i64:     # the reference may be null
    if value is present:
        return present.count
    return 0

def cell_is_set(cell: (Ledger?)&) -> bool:   # the reference is never null; the value may be
    return cell != null
```

`maybe_count` receives either a pointer to a `Ledger` or nothing. `cell_is_set` always
receives a pointer, to storage such as the global `ledger` above, and that storage may hold no
value.

## Using one

An optional borrow is used only after narrowing. There is no implicit unwrap: `edges.count` on
an unnarrowed `edges` is an error ("field access requires proven non-null reference").

Narrow with either spelling:

- `if edges is e:` binds `e` for the `then` block.
- `e = get edges else return` binds `e` for the rest of the block. A written type works too:
  `e: mutable darray[usize]& = get edges else return`. In place of `return`, `raise`, `break`,
  `continue` or `panic("...")` leaves in its own way.

Inside, `e` is an ordinary borrow under the normal borrow rules.

A null test narrows the optional under its own name. From there it is the value it holds, so it
can be declared, assigned, passed, returned or put in a field where one is expected, and used as an
operand. Without a test each of these is refused, as in `cannot assign i64&? to i64`. A reference to
a number is read:

```elisa
def size_or_one(held: i64&?) -> i64:
    return 1 if held == null
    size: i64 = held             # reads the number
    size + held + double(held)   # `double` takes an i64
```

`get held else other` gives what `held` holds, or else `other`. Where `other` may be null as well,
the whole is an optional again, and so it is with `try call() else other` and
`get values[at] else other`:

```elisa
def number_of(name: sview) -> i64?: ...

def first_known(name: sview, other: sview) -> i64?:
    get number_of(name) else number_of(other)          # an i64?

def known_or_zero(name: sview, other: sview) -> i64:
    get number_of(name) else get number_of(other) else 0
```

Where the value itself is wanted, as for `-> i64`, the first of the two is refused, and the message
names the alternative: `get fallback expects i64, got i64?: number_of(...) may be null itself`. An
alternative that a test has shown to hold a value counts as that value. The bootstrap compiler
refuses every other alternative that may be null, also where an optional is wanted.

An optional value (`i64?`, `Fault?`) is compared with `null` alone before a test, since it may hold
nothing: `fault() == Fault.Plain` is refused, and so is a comparison of two of them. Write
`if fault() is found:` and compare `found`. Two optional borrows may be compared; they are equal where
they lead to the same place, or are both null.

The test may also be written `held is null`, and `held is not null` for `held != null`.

`found = held` gives `found` the type of the value, here `i64&`. The same holds for an optional
value (`i64?`, `Pair?`), and for a field: `if holder.held != null:` narrows `holder.held`. A copy
(`other: i64&? = held`) has the same value as the original, so a test of either narrows both,
until one of them is given another value. The other keeps the value it has, and what a test has
shown about it.

For an optional value, `&pair` is then a reference to the value it holds, a `Pair&`, and so is
`pair` itself where a `Pair&` is expected. A function given one can change the value but not
empty the optional, so the test still counts after the call. Before a test, `&pair` is refused
there: `argument 1 to "left_of" expects Pair&, got stack Pair?&`.

A reference to a number is read where an optional number is expected too: after the test,
`size: i64? = held` holds the number.

The test stops counting where its branch ends, and where the optional may have been given another
value. For a local that is an assignment, or a call that takes it by `mutable &`. For a field it
is also an assignment to the struct it is in, or to the same field through a reference to that
struct. After an `if`, `match` or loop that may have changed the optional, test it again. A loop
that changes it is not covered by a test before the loop either: test it again inside. The test
does cover the loop where every value that the loop gives is known to be there: a reference, a
tested name, or a call of a function whose result is no optional.

Pass `&buffer` or `null` at the call site. An optional borrow can also be forwarded unchanged
to another function that takes one.

## Growth and regions

Growing a container through a narrowed optional borrow (`e.push(x)`) allocates in the
**caller's** region, exactly as `edges.push(x)` does through a plain `mutable darray[T]&`
parameter. The compiler threads the caller's region into the function for you.

A call that passes `null` for every argument tied to that region grows nothing, so the
region binds to the program-lifetime region and the call needs no region of its own.

The plain borrow's escape rules apply unchanged:

- Returning an optional borrow of a local is rejected.
- Storing a forwarded optional borrow into longer-lived storage is rejected.
- Pushing a locally built container into the caller's container through `e` is rejected, as
  it is through `T&`.

A typed reference alias of a borrow parameter (`alias: mutable darray[usize]& = edges`) names
the same container, so growth through it also lands in the caller's region.

## Struct fields and returns

`T&?` is accepted as a struct field and as a return type, as `T&` is. Existing code relies on
both: the C-library bindings return nullable handles (`-> void&?`), and `arena_dict_get_mut`
returns `mutable T&?`. They are checked by the same escape rules as `T&`.

Regression fixture: `test/repro/ownership_and_borrowing/references_and_optionals/optional_borrow_growth.elisa`, run by
`test/parity/ownership_and_borrowing/references_and_nullability/optional_borrow_smoke.sh`.

Null tests are covered by `test/parity/fixtures/proven_optionals/`, run by
`test/parity/semantic_analysis/branch_checks/proven_optional_values_smoke.sh`.
`src/parser/ast/optional_proofs/` finds where a proven optional is read. The type checks ask it
before they refuse one, through `src/semantic/ownership/borrows/proven_optionals.elisa`, and the
backend before it takes the value out.
