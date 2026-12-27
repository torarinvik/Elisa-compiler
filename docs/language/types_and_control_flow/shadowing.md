# Shadowing a name

A new local can reuse the name of a local or parameter from an outer block. Inside the inner
block the name then means the new local; the outer one is untouched and comes back when the
block ends. This is called shadowing.

## Shadowing needs a written type

Inside a nested block (an `if`, a loop, a `match` arm, any indented body), `name = value`
without a type is an error when `name` already names an outer local or parameter:

```elisa
def count(flag: bool) -> i64:
    total: i64 = 1
    if flag:
        total = 2        # error: shadows the outer local "total"
    return total         # would still be 1
```

The untyped form looks like an update, but it would declare a new local and leave the outer
`total` unchanged. The compiler reports:

```text
"total" = ... declares a new local that shadows the outer local "total"; write `total <- ...` to update it, or give the new local a type to shadow it on purpose
```

Choose what you meant:

- To change the outer variable, update it with `<-`. The outer local must be `mutable`:
  `total <- 2`.
- To make a new local with the same name, write its type: `total: i64 = 2`. A typed
  declaration always shadows, and may even have a different type from the outer name.

It is the same for each name that a line declares together: `low, high = (item, item + 1)` in a loop
with `low` and `high` as accumulators is an error, and `low, high <- (item, item + 1)` updates them.

The same holds for parameters: `value = 5` in a nested block of a function with a `value`
parameter is an error, and `value: i64 = 5` shadows it on purpose.

Names bound by a loop header (`for item in items`) or by a pattern (`Some(item)`,
`... as item`) are new bindings by construction and may shadow outer names freely.
