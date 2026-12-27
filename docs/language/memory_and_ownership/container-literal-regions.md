# Where container literals and comprehensions allocate

A non-empty `darray`, `dict` or `set` literal, and a `[x for x in ...]` comprehension that
builds a `darray`, allocates. It takes its region from its **destination**. (A comprehension
over a compile-time range that fills a fixed-size array allocates nothing; see
[filling a fixed-size array with a comprehension](fixed-array-comprehensions.md).) These
positions supply one:

- a binding, typed or inferred: `xs: darray[i64] = [x for x in 0..<n]`;
- an assignment: `xs <- [x for x in 0..<n]`;
- a struct field: `Holder{items: [x for x in 0..<n]}`;
- an element or a field of a reference parameter: `rows[0] <- [1, 2]` or `holder.items <- [1, 2]`,
  where the caller's `rows` or `holder` keeps it. It is built in the region that the caller keeps
  that parameter in, and so is a clone or a call result stored there;
- the body of a function whose return type is a container, or whose body already allocates
  (the compiler wraps such bodies in an automatic region);
- anything inside a `region NAME(...):` block (see [regions](regions.md));
- the argument of `xs.push(...)`, which is built in the region of `xs`, also where `xs` is a
  reference parameter;
- an argument of a call whose parameter is written as a `darray`, `dict` or `set`:
  `total([1, 2, 3])`. It is built in the region of the function that the call is written in, or,
  if the callee hands it on in its result or stores it, where that result or owner lives. A
  comprehension is taken where the parameter is a `darray` by value or a `darray[T]&`;
- for a comprehension only, the single argument of `xs.extend(...)`, which appends straight
  into `xs`. `xs.extend(&[...])` still needs a destination.

A nested comprehension used as an element inherits the outer container's
destination. For example, `rows: darray[darray[i64]] = [[0 for _ in 0..<n] for _ in 0..<n]`
allocates the rows in the destination region. Iterables, filters and arguments
to calls within an element expression do not inherit it.

Everywhere else there is no destination, and the expression is rejected (stage0 rejects it as
an argument too):

```
comprehension has no region to allocate in; it takes one from its destination: annotate the
binding, use a matching return type, or store it in a struct field (a call argument supplies none)
```

For a comprehension, that covers:

- a call argument that is borrowed with `&`, or that goes to a generic parameter or a method;
- a `for` iterable;
- the receiver of a field or method access.

A literal can also become a fixed `array[T, N]`, which needs no region.

What the storing statement makes is what goes to the caller's region. An array that a local of the
function already names, one made inside a `region` block, and a call result that may look at a local
stay where they are, and storing one in a reference parameter is refused.

## Fix

Bind the value first, then pass the binding:

```
items: darray[i64] = [x.i64() for x in 0..<count]
total(&items)
```

A borrowed literal such as `&[1, 2, 3]` is a fixed array, not a darray. Passing it to a
`darray[T]&` parameter is a type mismatch, not a region error.
