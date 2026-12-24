# Values and references: branches, results and fallbacks

The branches of a conditional, and the arms of a `match` or `catch` that yields a value, must
agree on whether they give a value or a reference to one. A `darray[T]` is its pointer, length
and capacity; a `darray[T]&` is only the address of them. No type holds both, so the compiler
refuses the pair:

```elisa
def shortened_total(values: darray[i64]&, shorten: bool) -> i64:
    total(without_first(values) if shorten else values)
```

```text
ternary branches are incompatible: darray[i64] and darray[i64]&
```

Keep the two cases apart, so that each gives what it has:

```elisa
def shortened_total(values: darray[i64]&, shorten: bool) -> i64:
    return total(values) if not shorten
    shortened: darray[i64] = without_first(values)
    total(&shortened)
```

## Numbers

A number, a `bool` or a `char` is read through a reference where the place the conditional is
given to has that same type: a typed local, an assignment, a parameter or a result.

```elisa
size: i64 = counted if known else size_reference    # reads `size_reference`, an i64&
size = counted if known else size_reference         # refused: i64 and i64&
```

The arms of a `match` or `catch` are never read this way, even for a typed local.

## Optionals

A value beside an optional of its type makes that optional, in either order:

```elisa
chosen = pair if known else maybe_pair    # a Pair beside a Pair?: chosen is a Pair?
```

Where a null test has shown that the optional holds a value, it counts as that value. A number
behind an optional reference is then read as it is through any other reference:

```elisa
if held != null:                              # held: i64&?
    size: i64 = counted if known else held    # reads `held`
```

## Numbers

A float beside an integer makes a float, whichever comes first, also where one is a literal:

```elisa
chosen = whole if flag else part    # an i64 beside an f64: chosen is an f64
```

Declare the type where the branches are integers of two widths, as in
`size: i64 = small if flag else large`. Without it the value would have the type of the first
branch, so a wider integer after it is refused.

The elements of a list that is written without a type follow the same rules. A number written
out takes the type of the others, and a string literal beside an `sview` is one:

```elisa
values = [1, part]                # part: f64, so both are f64
for text in ["name", name]:       # name: sview, so both are sviews
    print(text)
sizes = [small, large]            # refused: a u8 is too narrow for this i64
sizes: i64[2] = [small, large]    # the declared type decides
```

Tuples in such a list do so part by part: `[(1, 1), (2, part)]` holds an integer and an f64 each.

## `null` beside a value

`null` joins a value only where an optional is expected: a typed local, an assignment, a
parameter or a result. Elsewhere the pair is refused. An arm of a `match` expects nothing, so
there one arm has to yield an optional itself.

```elisa
found: Pair? = own if known else null    # an optional is expected
found = own if known else null           # refused: Pair and null
```

`null` beside a reference needs no declared type: it is an absent reference.

## Results

A function returns what it declares. A function declared `-> Pair&` that returned a `Pair` of
its own would hand out the address of storage that ends with the call, so this is refused, and
so is a reference returned where a value is declared:

```elisa
def latest(pairs: darray[Pair]&) -> Pair&:
    pairs[0]     # refused: return type expects Pair&, got Pair
```

Write `&pairs[0]` for the address of the element, or declare the function `-> Pair`. A number
is read through a reference to the same type of number, so `-> i64` accepts an `i64&`.

## Fallbacks

In `get found else other`, `other` has the type `found` may hold: a `Pair` for a `Pair?` and a
`Pair&` for a `Pair&?`. Any number stands in for any other, read through a reference if need
be.

```text
get fallback expects Pair&, got Pair
```

## Where the check lives

`src/semantic/type_checks/branch_values/` works out each value's type and refuses the mismatch
at the same place and in the same words as Elisa-core. The backend checks the LLVM type of a
branch's value before it stores the value in the slot the branches share, and declines to
compile the function when the two differ.
`src/backend/expressions/codegen_branch_types.elisa` works out the type that the branches share
where one is an optional, and reads an optional shown to hold a value.
