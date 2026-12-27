# Making a view of an array

A `view[T]` is a borrowed window onto values that something else owns. Elisa makes a view of
an array by slicing it, whole or in part:

```elisa
def total(values: view[i64]) -> i64:
    for value in values |sum: mutable i64 = 0| -> sum:
        sum += value

def sums() -> i64 can[Memory.Allocate]:
    runs: darray[i64] = [1, 2, 3, 4]
    fixed: i64[2] = [5, 6]
    total(runs[0:runs.count]) + total(runs[1:3]) + total(fixed[0:2])
```

A half-open range written as the subscript is the same slice: `runs[1..<3]` is `runs[1:3]`.

Use `for index, value in values.enumerate():` to read both the position and
the element. Positions start at zero within the view, including when its
first element lies partway through the original array. An empty view runs
the loop zero times.

An array itself is not a view. That holds for a dynamic array (`darray[T]`), a fixed-size
array (`T[N]`), a reference to either and an array literal. Wherever a `view[T]` is expected,
the compiler refuses the array rather than turning it into a view behind your back:

| Where the view is expected | Refusal |
| --- | --- |
| an argument | `argument 1 to "total" expects view[i64], got darray[i64]` |
| a method call's receiver, `runs.total()` | `struct "DynArray" has no field "total"` (a dynamic array) or `field access requires struct type, got i64[2]` (a fixed-size array) |
| a typed binding | `variable "window" expects view[i64], got darray[i64]` |
| an assignment | `cannot assign darray[i64] to view[i64]` |
| a returned value | `return type expects view[i64], got darray[i64]&` |
| a struct literal's field | `struct literal field "values" expects view[i64], got darray[i64]` |

A reference is spelled the way it was declared or made: `darray[i64]&` for a reference
parameter, `mutable darray[i64]&` for a mutable one, and `stack darray[i64]&` for `&runs`
where `runs` is a local. The fix is the same everywhere: pass, keep or return a slice such as
`runs[0:runs.count]`, which Stage1 also accepts as `runs[:]`
(see [the sequence protocols](../types_and_control_flow/sequence-protocols.md)).

## A view is not an array either

A view owns none of the elements it sees, so it stands for no array: not for a `darray[T]`,
not for a reference to one and not for a `T[N]`. The compiler refuses it at the same places,
with the two types the other way around: `argument 1 to "total" expects darray[i64], got
view[i64]`, `variable "part" expects darray[i64], got view[i64]`, `cannot assign view[i64] to
darray[i64]`, `return type expects darray[i64], got view[i64]` and `struct literal field
"values" expects darray[i64], got view[i64]`. A method call on a view whose function takes an
array is `struct "DynArrayView" has no field "total"`. A slice of something writable is
spelled `mutable view[i64]`.

Take a view in the function when it only reads the elements. When it needs an array of its
own, copy them into one:

```elisa
def copied(part: view[i64]) -> darray[i64] can[Memory.Allocate]:
    [value for value in part]
```

## A view must not outlast what it sees

What a function makes ends with it, unless it is returned or moved to the caller. The compiler
refuses to leave a view of it behind, where the caller would read memory that has been freed:

```elisa
struct Kept:
    mutable values: view[i64]

def keep(kept: mutable Kept&, list: darray[i64]&) -> void:
    kept.values <- list[:]           # fine: the list is the caller's

def fill(kept: mutable Kept&) -> void can[Memory.Allocate, Abort.Panic]:
    made: darray[i64] = [5, 6]
    kept.values <- made[:]           # refused
    kept <- Kept{values: made[:]}    # refused: the same store, as a whole value
    keep(kept, made)                 # refused: `keep` leaves a view of `made` in `kept`
```

It does not matter how the value is written (a struct, a tuple, an enum, an optional, an `if`, a
`match`, a call's result), nor how many calls lie between, and a global counts as the caller's.
A call through a function value is judged as if the function kept whatever it is given.
A fixed-size array that a call gives by value lies in the function that wrote the call, also without
a name: `total(made()[:])` is fine, and giving back `made()[:]`, or `held().buffer[1:]`, is refused.
Store a copy instead, in a field that owns it: `darray[i64]` for `view[i64]`, `dstr` for `sview`.

## Views that may write

A `view[T]` only reads the elements it sees. A `mutable view[T]` may write them too. A slice
may write what its source may: a slice of a `mutable` local or of a `mutable darray[T]&`
parameter is writable, and a slice of an array the function was only given to read is not.
A name that a loop header declares is mutable without the keyword, so a slice of
`room` in `for number in 0..<count |room: darray[i64] = [0, 0]| -> room:` is writable too.
A captured name, `|room|`, stays what it is outside the loop.

A writable view stands for a read-only one, but not the other way around. Otherwise a
function could overwrite data it was only given to read:

```elisa
def first_two(values: darray[i64]&) -> view[i64]:
    values[0:2]

def overwrite(values: darray[i64]&) -> void:
    window: mutable view[i64] = first_two(values)  # refused
    window[0] <- 99
```

The refusal names both types, as in `variable "window" expects mutable view[i64], got
view[i64]`. An assignment, an argument and a returned value are refused the same way. When
either value of a conditional is read-only, so is the conditional.

A name that is not `mutable` keeps the value it was given, so handing it to a function that
writes is refused too, whether it is given as `append(&values)`, as `append(values)` or as the
receiver in `values.append()`: `argument 1 to "append" expects mutable darray[i64]&, got stack
darray[i64]&`. The method `values.view()` always gives a read-only view; write `values[:]`
where the elements are to be written.

`mutable` before the name is something else: `mutable window: view[i64]` can be given another
view later, but never writes the elements. Use it to move a read-only view along an array. In a
struct, `window: mutable (view[i64])` says the same, and `mutable window: view[i64]?` may also
hold none.

To write many elements at once, store into a slice: `window[:] <- other` copies the elements of
`other`, while `window <- other` makes the name `window` stand for another view (see
[storing into a slice](slice-stores.md)).

## Views of constants

A `const` array lies in the program's read-only data. A view of it is therefore good for as long
as the program runs: a function may return it, and a struct, a list or a global may keep it.

```elisa
const SIZES: i64[3] = [4, 8, 16]

struct Plan:
    sizes: view[i64]

def plan() -> Plan:
    Plan{sizes: SIZES[:]}
```

In return nothing writes a constant or a part of one. `SIZES[0] <- 1`, `SIZES[:] <- other` and
`for mutable size in SIZES:` are refused with `cannot write to constant "SIZES"`, a `mutable T&`
made of a part of it, such as `&SIZES[0]`, with `a mutable reference cannot point into constant
"SIZES"`, and its slice where a `mutable view[T]` is expected like that of any array which is
only read. To change the values, copy them first: `sizes: mutable i64[3] = SIZES`.

## Strings as byte views

A string view (`sview`) is a byte pointer and a length, the pair a view is, and nothing
writes through it. So a string view, a slice of any string and a string literal stand for a
read-only `view[u8]`: as an argument, a method call's receiver, a typed binding and a struct
literal's field.

```elisa
def total(bytes: view[u8]) -> i64:
    for byte in bytes |sum: mutable i64 = 0| -> sum:
        sum += byte.i64()

def name_total(name: sview, grown: dstr) -> i64:
    total(name) + total(name[1:3]) + total("ab") + total(grown[0:grown.count])
```

Beside a `view[u8]` in the branches of an `if` or a `match`, a string is that view too, so
`"0"[:] if empty else digits` is a read-only `view[u8]`.

A string stands for no other view, and the compiler refuses it there:

| The string given | Refusal |
| --- | --- |
| for a view of another element type | `argument 1 to "widths" expects view[i64], got sview` |
| for a `mutable view[u8]`, which may write the bytes | `argument 1 to "poke" expects mutable view[u8], got sview` |
| a `cstr`, which has no length | `variable "bytes" expects view[u8], got cstr` |
| a `dstr`, a growable string that owns its bytes | `argument 1 to "first" expects view[u8], got darray[u8]` |

Like a dynamic array, a `dstr` becomes a view by slicing it, as `grown[0:grown.count]` above.
