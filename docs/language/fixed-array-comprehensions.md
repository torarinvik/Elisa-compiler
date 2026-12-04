# Filling a fixed-size array with a comprehension

A comprehension `[value for index in start..<end]` usually builds a `darray`. Where a
fixed-size array `T[N]` is expected instead, and both bounds of the range are compile-time
integers, it fills that array directly. No region is needed and no `darray` is made along
the way.

```elisa
module Places:
    public:
        const COUNT: u32 = 5

        def offsets(base: u32) -> u32[COUNT]:
            values: u32[COUNT] = [base + index for index in 0..<COUNT]
            values
```

A comprehension fills the array in every position that expects one:

- a typed binding: `values: u32[4] = [...]`;
- an assignment to a binding declared as an array: `values <- [...]`;
- a `return`, or a function's last value, when the function returns `T[N]`;
- an argument for a `T[N]` parameter;
- a struct field declared as `T[N]`.

Parentheses, both branches of a conditional (`[...] if wide else [...]`) and the last value
of a value block pass the array on to the comprehension inside them.

A bound may be an integer literal, a constant (also one from another module, such as
`Shapes::WIDTH`), a postfix integer cast such as `4.u32()`, or arithmetic on those. A local
variable is never a compile-time bound, even one that is never changed.

## When it is refused

The range must make exactly as many values as the array holds. Otherwise the comprehension
is refused with both lengths:

```
array comprehension expects 5 elements, got 4
```

These comprehensions build a `darray`, a `set` or a `dict`, never a fixed-size array, so a
fixed-size array refuses them:

- a range whose bounds are not both compile-time integers, such as `0..<count`;
- a range other than `start..<end`, such as `start..=last`;
- a comprehension with an `if` filter or `by par`;
- a set comprehension `{x for ...}` or a dict comprehension `{k: v for ...}`;
- any comprehension given to an array whose length is not a compile-time constant, such as
  `u32[N]` inside a function that is generic over `N`.

The refusal names the destination, the way any other type mismatch does:

```
variable "values" expects u32[4], got darray[u32]
cannot assign darray[u32] to u32[4]
return type expects u32[4], got darray[u32]
argument 1 to "Shapes.total" expects u32[WIDTH], got darray[u32]
struct literal field "items" expects u32[WIDTH], got set[int]
```

A binding, an assignment and an argument also refuse the `darray` for having no region to
allocate in, unless a region around the code gives it one (see
[where container literals and comprehensions allocate](container-literal-regions.md)).
