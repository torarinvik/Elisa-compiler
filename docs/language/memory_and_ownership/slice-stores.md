# Storing into a slice

`<-` after a slice stores into the elements the slice covers, all of them at once:

```elisa
def doubled(places: view[i64], output: mutable view[i64]) -> void can[Abort.Panic]:
    output[0:places.len] <- places                            # copies the elements
    output[0:places.len] <- [place * 2 for place in places]   # stores computed values
    output[:] <- [0 for _ in output]                          # clears every element
    output[0:3] <- [1, 2, 3]                                  # stores a list
```

The target may be a slice of anything whose elements you may write: a `mutable view[T]`, a
`mutable darray[T]`, a mutable `T[N]`, a field or an element that is one of these. `[:]` is
the whole of it.

No array is made on the way, so a slice store needs no region and no `Memory.Allocate`. It
needs `Abort.Panic`, as storing one element does.

## The lengths must agree

A slice store writes every element of the slice, and uses every value. When both lengths are
known while compiling, a difference is refused:

```
the slice has 3 elements, got 2 values
```

Otherwise the lengths are compared once, before the first element is stored. If they differ,
the program stops as it does for an index past the end, and nothing has been stored. Values
are never left out. To store fewer, say which: `output[0:places.len] <- places`.

A slice that reaches past the end of its array covers only the elements that exist, as it
does everywhere else. `output[0:10]` of an array with 4 elements therefore takes 4 values.

## Copying: `output[a:b] <- source`

The source is an array, a `darray`, a view or a string's bytes. Its elements must have the
type the slice holds; to convert them, compute them: `output[:] <- [value.f32() for value in
source]`.

The source and the target may overlap. The result is as if the source had been read
completely first:

```elisa
values[1:values.len] <- values[0:values.len - 1]   # moves every element up by one
```

`output[a:b] <- first if wide else second` stores the one that is chosen.

## Computing: `output[a:b] <- [value for item in source]`

The comprehension may go over whatever a `for` loop with a known number of steps goes over:
an array, a view, a string, a range with or without a step, `source.enumerate()`, or
[several arrays at once](../types_and_control_flow/sequence-protocols.md#several-arrays-at-once):

```elisa
output[:] <- [byte ^ key for byte, key in input.zip(stream[0:input.len])]
```

Nested
`for` clauses store the values in the order they are written:

```elisa
output[:] <- [row * width + column for row in 0..<height for column in 0..<width]
```

What the clauses go over is evaluated once, before the slice and before the first store. An
inner clause may therefore not depend on the name of an outer one. Then each value is computed
and stored before the next one is computed.

A comprehension with an `if` filter is refused, because how many values it gives is not known
before it ran. Push the values into a `darray`, or choose between two values for each element:
`[value if value > 0 else 0 for value in source]`.

### Reading the target

A value may read the element it replaces, and elements further on. They still hold what they
held before:

```elisa
values[:] <- [value * scale for value in values]
sums[:] <- [sums[i] + given[i] for i in 0..<sums.len]
```

A value may not read any other element of the same array, which may already have been
replaced. Read from a copy instead:

```elisa
values[1:] <- [value for value in values[:n - 1]]           # refused
values[1:] <- [value for value in values[:n - 1].clone()]   # right
```

The compiler compares places by their names. It does not see that two views given to a
function, or a view kept in a struct, cover the same elements. For two parameters nothing has
to be seen: a call may not give a function a `mutable view` together with another argument
that overlaps it (see [call-argument exclusivity](call_argument_exclusivity.md)).
Where a view reaches the elements in another way, the values are computed and stored one after
the other, as in the loop, so a value then reads what earlier steps stored. A copy without a
comprehension is right for every overlap, seen or not.

### A list: `output[a:b] <- [first, second]`

All values of a list are computed before the first is stored, so this exchanges two elements:

```elisa
pair[0:2] <- [pair[1], pair[0]]
```

## Changing every element: `output[a:b] /= value`

`/=`, `+=` and the other compound operators change the elements instead of replacing them. They
take one value for all elements, or a value for each from a slice, a comprehension or a list:

```elisa
beliefs[start:start + states] /= total             # divides every element by `total`
sums[:] += [value * weight for value in values]    # adds to each element its own value
output[:] ^= stream[0:output.len]                  # combines each element with its own
```

Every operator works that an element takes, with the same conversions as `x[i] /= value`.
The one value is computed once, before the first store. So `values[:] /= values[0]` divides
every element by what the first one held before. A loop with `values[i] /= values[0]` does not:
its first step turns `values[0]` into 1, and it divides the others by that.

`output[:] <- 0` is refused although `output[:] += 1` is not: `<-` replaces the elements by a
list of as many values, while a compound store changes each element by an amount.

A sequence that is neither a slice nor in brackets is refused, as in `output[:] += places`: write
`output[:] += places[:]`.

## What is refused

| Written | Refusal |
| --- | --- |
| `output[:] <- 0` | ``a slice takes a list of values, got one int; to give each element this value, write `[value for _ in output]` with the slice for `output` `` |
| `output[:] <- place * 2 for place in places` | the values of a comprehension stand in brackets |
| `output[:] = places` | `` `=` gives a new name its value; write `<-` to store into the elements of a slice`` |
| `rows[:] <- others`, where the elements are arrays that own their memory | `elements of type darray[i64] hold memory of their own, which a slice store would share` |
| `flags[:] <- numbers`, with elements of another type | `the slice holds elements of type bool, got elements of type i64` |
| `output[:] += places` | ``a compound store combines every element with one value, or each with its own from a slice, `source[:]`, or a list in brackets, `[value for value in source]` `` |

A view of something short-lived is refused as an element here wherever it is refused in
`output[index] <- view`.

## A view's name without brackets

`window <- other`, without a slice, stores no elements. It makes the name `window` stand for
another view, and needs `mutable window: view[T]`, a name that may change. To write the
elements that `window` sees, write `window[:] <- other`.
