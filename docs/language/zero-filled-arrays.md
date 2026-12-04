# Starting a value at zero: `zeroed` and `[]`

`zeroed` gives a value whose every byte is zero: `0` for a number, `false` for a `bool`, and
the same for each field of a struct and each element of an array.

```elisa
origin: Point = zeroed
counts: mutable u32[8] = zeroed
```

For a fixed-size array `T[N]`, `[]` means the same thing. An empty literal lists no values,
and where an array of a known length is expected it gives that array with every element
zero. It reads well as the starting value of a loop that fills the array:

```elisa
module Loads:
    public:
        const COUNT: u32 = 4

        def doubled(source: f32[COUNT]) -> f32[COUNT]:
            for each in 0..<COUNT |values: mutable f32[COUNT] = []| -> values:
                values[each] <- source[each] * 2.0
```

`[]` fills a fixed-size array in every position that expects one:

- a typed binding: `values: f32[4] = []`, `mutable` or not;
- a loop's header, as above;
- an assignment to a binding declared as an array: `values <- []`;
- a `return`, or a function's last value, when the function returns `T[N]`;
- an argument for a `T[N]` parameter;
- a struct field declared as `T[N]`.

The length may be an integer or a constant, also one from another module, such as
`f32[Loads::COUNT]`.

## When it is refused

Only `[]` is the zero-filled form. A literal that lists some values must list exactly as many
as the array holds:

```
array literal expects 4 elements, got 1
```

Because `[]` fills the array with zeros, it is refused where `zeroed` is: for elements whose
zero is not a valid value, such as a struct with a reference field (a reference may never be
null) or an `sview` (a view always points at live memory).

A `darray` is not filled: `values: darray[f32] = []` is an empty `darray`, with no elements
at all (see [where container literals and comprehensions allocate](container-literal-regions.md)).
