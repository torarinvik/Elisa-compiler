# The length of a fixed-size array

A fixed-size array `T[N]` holds exactly `N` values, and `N` is known when the program is
compiled. `N` may be 0, also through a constant: such an array takes no room, is written `[]`, and has no
element to read. Its two fields `count` and `len` both read that length, as a `usize`. They read
the same through a reference to the array, and nothing is loaded from the array to answer
them.

The length is written out: a number, a constant, or arithmetic on them. A parameter or a local of
the running program is no length, and neither is `_`, which does not ask for the length to be
counted from the value. Both are refused at the length:

```
array size must be a compile-time integer
```

The two fields of an array of nine numbers:

```elisa
def lengths(values: u32[9]&) -> usize:
    values.count + values.len
```

Any other field of a fixed-size array is refused, the way a field of any value that is not a
struct is:

```
field access requires struct type, got u32[3]
```

Because the length is known, a comprehension or a fold can read a fixed-size array the way it
reads a `darray`:

```elisa
struct Place:
    buffer: u32

def total(places: Place[3]) -> u32:
    (sum + place.buffer for place in places with sum: u32 = 0)
```

To build a fixed-size array from a comprehension instead, see
[filling a fixed-size array with a comprehension](../memory_and_ownership/fixed-array-comprehensions.md).
