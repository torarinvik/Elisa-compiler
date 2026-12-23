# Fold comprehensions

A fold comprehension computes one value from a walk over a source. It is an expression, so it
replaces a loop that declares a mutable local before it and reads the local after it.

```elisa
total: i64 = (sum + value for value in values with sum: i64 = 0)
```

`with` declares the accumulator and the value it starts from. The part before `for` is the
body: the accumulator's next value, computed once for each item. The fold's value is the
accumulator after the last item. The accumulator's type may be left out when the starting
value fixes it.

The source is anything a `for` can walk, which is every type that satisfies `Iterable[T]`
(see [the sequence protocols](sequence-protocols.md)): a dynamic or fixed-size array, a view,
a string, a range, a set, a dict, `rev(source)`, `source.enumerate()`,
[`first.zip(second)`](sequence-protocols.md#several-arrays-at-once), and a user type that
joined `Seq[T]` or `Iterable[T]`.

## The clauses

```
( [name [: T] = value,]... body [, body]...
  for item [, second] in source
  [while condition]
  [if condition]
  with accumulator [: T] = start [, accumulator [: T] = start]...
  [by par] )
```

Each iteration runs the clauses in the order they are written: the head bindings, then the
`while` condition, then the `if` condition, then the bodies.

### Head bindings

A name bound before the body is computed once for each item, and the conditions and the body
can read it:

```elisa
(weighted = value * weight, sum + weighted for value in values with sum: i64 = 0)
```

### Two loop variables

A fold binds two loop variables wherever a `for` does: a position and an item from
`enumerate()`, and a key and a value from a dict.

```elisa
(sum + value * position.i64() for position, value in values.enumerate() with sum: i64 = 0)
(sum + key + value for key, value in scores with sum: i64 = 0)
```

### `if`: skipping items

An item for which the `if` condition is false leaves the accumulators as they are.

```elisa
(sum + value for value in values if value > 0 with sum: i64 = 0)
```

### `while`: stopping early

The fold ends before the first item for which the `while` condition is false. The remaining
items are not read. The condition can read the item, the head bindings and the accumulators.

```elisa
# The position of the first `wanted`, or `values.len` when there is none.
(position + 1 for value in values while value != wanted with position: i64 = 0)

# Stop adding once the sum has reached the limit.
(sum + value for value in values while sum < limit with sum: i64 = 0)
```

### Several accumulators

A fold may carry several accumulators. It then has one body for each, in the same order, and
its value is a tuple of the accumulators in that order.

```elisa
lowest, highest = (value if value < low else low, value if value > high else high for value in values with low: i64 = first, high: i64 = first)
```

The accumulators are updated together: every body reads the values the accumulators had when
the iteration began, whatever the order of the bodies. This fold therefore steps a Fibonacci
pair, and would not if `current` were assigned before `next` was computed:

```elisa
pair = (next, current + next for step in 0..<10 with current: i64 = 0, next: i64 = 1)
```

A fold with a different number of bodies and accumulators is refused.

These clauses mirror the accumulators of a loop expression, where
`for item in source |sum: i64 = 0, count: i64 = 0| -> (sum, count):` declares the same
state in the loop's header. Use the loop expression when an iteration needs statements; use
the fold when each next value is an expression.

## How a fold is compiled

A fold is the loop a programmer would write, and costs the same. Two shapes get more:

- A fold whose body is `accumulator + expression` or `accumulator * expression`, with a
  number as the starting value, a plain name as the source, one loop variable and no
  `if`, `while` or head binding, is compiled into eight independent lanes that the
  optimizer turns into vector instructions. Lanes of integers add in the type of the
  accumulator, so a sum that it does not hold ends the program. Lanes of floats add in `f64`,
  and the total is rounded once to an accumulator of a smaller type; arrays too short for the
  lanes are added the same way. A fold in any other shape adds in its accumulator's type. Over a source without
  positions, such as a set or a type that joined `Iterable[T]`, the same fold runs as the plain
  loop.
  Eight lanes add floats in another order than they are written in, so the last bits of a
  float sum or product may differ from those of the written loop. With `-fstrict-fp` a fold
  over floats runs as the plain loop and gives the same bits; integers keep their lanes.
- `by par` after the starting value asks for a parallel reduction of the same shape.

## What Stage0 accepts

The Go reference compiler has the fold with one loop variable, one accumulator, the `if`
condition and head bindings, over an array or a range. Two loop variables, `while`, several
accumulators and the other sources are Stage1's, and their checks run on Stage1 only. The eight
lanes of Stage0 add in the type of the starting value, so a sum of `i32` values that is too large
is cut there instead of ending the program.
