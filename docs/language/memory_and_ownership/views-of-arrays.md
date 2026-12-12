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
`runs[0:runs.count]`.
