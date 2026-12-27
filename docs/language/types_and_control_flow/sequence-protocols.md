# Sequence protocols: `Iterable[T]` and `Seq[T]`

Two built-in protocols say what a `for` loop, a comprehension, a fold and a query can read.
They are declared in the runtime prelude (`elisacore_std/runtime.elisa`), beside the operator
protocols.

- **`Iterable[T]`** is anything that hands out values of type `T` one after another.
- **`Seq[T]`** is an `Iterable[T]` that also knows its length and can be read at a position.

Both are resolved for the concrete type when the program is compiled. Nothing is boxed and no
call goes through a table: a loop over a `darray` compiles to the same code whether the
function names `darray[i64]` or a type bound by `Seq[i64]`.

## Which types satisfy them

| Type | `Iterable[T]` | `Seq[T]` | `T` |
| --- | --- | --- | --- |
| `darray[T]`, `T[N]`, `view[T]`, `mutable view[T]` | yes | yes | the element |
| `sview`, a string literal, `dstr` | yes | yes | `u8` |
| `cstr` | yes | no: it has no stored length | `u8` |
| a range, `a..<b` or `a..=b` | yes | no | the counter |
| `set[T]` | yes | no: it has no positions | the element |
| `dict[K, V]` | yes | no | `K` with one loop variable, `K` and `V` with two |
| `source.enumerate()` | yes | no | a position and the element, as two loop variables |
| `first.zip(second)` | yes | no | an element of each, as one loop variable each |
| `rev(source)` | yes | no | the element |

A reference to one of these types satisfies what the type satisfies.

`rev` walks an array, a view or a string from its last item to its first. In
`rev(source.enumerate())` each item keeps its own position, so the positions count down. A
range is walked from its last value: `rev(0..<4)` gives 3, 2, 1, 0, and `rev(1..<9..3)` gives
7, 4, 1.

## Several arrays at once

`first.zip(second)` goes over two arrays, views or strings of the same length together, and
`first.zip(second, third)` over three, with as many more as the loop has names for. A `for`
loop, a comprehension, a fold and a query take it:

```elisa
for name, count in names.zip(counts):
    report(name, count)
products: darray[f64] = [value * weight for value, weight in values.zip(weights)]
total: f64 = (sum + value * weight for value, weight in values.zip(weights) with sum: f64 = 0.0)
same: bool = all left, right in first.zip(second) where left == right
```

`first.zip(second).enumerate()` puts the position before the elements: `for place, left, right
in first.zip(second).enumerate():`. `_` leaves out an element that is not needed.

The lengths are compared once, before the first pass. When they are known while compiling, a
difference is refused; otherwise it stops the program, as an index past the end does. To go
over part of a longer array, say which: `input.zip(stream[0:input.len])`.

`zip` makes no array and no pairs. The elements are read in place, and the loop is the one
that indexes every array at the same position, without a check at each position. It is
part of the loop and no value of its own, so it cannot be kept in a name. It goes neither
with `mutable`, `by par` or `rev`, nor with a second `for` clause.

## One length

Every built-in type with a length answers `value.len`. `value.count` is accepted on the same
types and means the same thing, so existing code keeps compiling; new code and the
documentation use `len`. The length is a `usize`, except on a string view, where it stays the
`i64` it has always been. This holds for `darray`, `dstr`, `dict`, `set`, fixed-size
arrays, views and string views. A `cstr` has no stored length: `value.len` on it counts the
bytes up to the terminator, as before.

A loop, a query, a slice and `zip` go over every byte of a text that is written there, also over a
zero byte: `for byte in "a\0b"` has three rounds. A name without a type of its own, `text = "a\0b"`,
is a `cstr`, which ends at its first zero byte; `text: sview = "a\0b"` keeps all three.

Before this, a `darray` had only `count` and a view only `len`, so a function could not be
written once for both, and a fold over a view failed because its lowering read `count`.

## Slices without an end

A slice may leave out either bound: `values[start:]` runs to the end, `values[:end]` starts
at zero, and `values[:]` is the whole collection. The result is the same view that
`values[start:values.len]` makes.

## How a user type joins

A type joins `Seq[T]` by saying how long it is and what is at a position:

```elisa
struct Ring:
    slots: i64[8]
    used: usize

impl Seq[i64] for Ring:
    def __len__(self: Ring&) -> usize:
        self.used

    def __at__(self: Ring&, position: usize) -> i64:
        self.slots[position]
```

That is enough for `for slot in ring:`, for comprehensions, folds and queries over `ring`,
and for `ring.len`. A `Seq[T]` needs no separate `Iterable[T]` implementation: the compiler
walks it by position. Joining `Seq[T]` does not give the type `ring[position]`; that spelling
belongs to the `Index` protocol, which a type may implement beside this one.

A type without positions joins `Iterable[T]` with a cursor: a small value that marks where
the walk stands.

```elisa
struct Countdown:
    from: i64

impl Iterable[i64] for Countdown:
    type Cursor = i64

    def __start__(self: Countdown&) -> i64:
        self.from

    def __more__(self: Countdown&, cursor: i64) -> bool:
        cursor > 0

    def __item__(self: Countdown&, cursor: i64) -> i64:
        cursor

    def __advance__(self: Countdown&, cursor: i64) -> i64:
        cursor - 1
```

`for value in countdown:` then reads as this loop, and compiles to it:

```elisa
cursor: mutable Cursor = countdown.__start__()
while countdown.__more__(cursor):
    value = countdown.__item__(cursor)
    cursor <- countdown.__advance__(cursor)
    ...
```

The cursor moves on before the body runs, so `continue` in the body cannot skip the step.

The cursor is passed and returned by value, so a walk holds no reference into the collection
and needs no allocation.

## Demand-driven iteration with ScopedIterable[T]

Use [ScopedIterable](../../../test/repro/collections/sequence_protocols/scoped_iteration.elisa)
for a producer that must wait until the consumer asks for another item.
Implement `__open_cursor__` in place of `__start__`, plus `__more__`,
`__item__`, `__advance__` and `__close_cursor__`. The close method takes
the receiver and current cursor and returns void. Choose one iteration
protocol per type. Positional and ordinary cursor iteration take precedence.

The compiler opens once per walk and tests the initial cursor before reading.
After each body, including a `continue`, the next request advances once.
A `break`, short-circuit query, return or propagated error closes the
current cursor without advancing. Exhaustion closes the terminal cursor,
even for an empty source. The compiler registers that cleanup as a block
defer around the loop.

The cursor is still a copyable value. Keep resources in the producer's
context and use a cursor that identifies the current position. This
protocol alone does not enforce linear ownership of a copied cursor.

## As a bound

Either protocol bounds a type parameter, or stands in a parameter's type as shorthand for
one (see [protocol parameters](protocol-parameters.md)):

```elisa
def total(values: Seq[i64]&) -> i64:
    (sum + value for value in values with sum: i64 = 0)
```

`total` accepts a reference to a `darray[i64]`, an `i64[4]` or a `Ring`, and a separate copy
of it is compiled for each.

## Limits

- A bound is checked by protocol name. `Seq[i64]` and `Seq[u8]` are not yet told apart at the
  call, so a wrong element type is reported inside the function's copy, not at the call.
- Built-in types are not checked against a bound at all, and a struct passed by reference is
  not either: a type that has not joined the protocol is refused when its copy of the
  function is compiled.
- `sum` and `product` queries read positions and do not yet walk a `set`, a `dict` or a type
  that joined `Iterable[T]`; a fold does.

## What Stage0 accepts

Stage0 supports concrete implementations of `Iterable[T]` and
`ScopedIterable[T]` with a single forward value binding. The shared
scoped iteration fixture checks loops, a short-circuit query, a fold and
a list comprehension. Dynamic arrays also accept `len` as an alias for
`count`. The full sequence suite, including positional `Seq[T]` iteration
and open-ended slices, remains Stage1-only.
