# Stable-base darrays

A view or a reference into a `darray` normally becomes stale when the array
grows, because growth may move the buffer. The storage-view check rejects a use
of such a view after a `push` or a `clear` of its source.

A function-local `mutable darray` of scalars is exempt when the compiler can
give it a base that never moves. Such an array gets an arena of its own that
reserves a large address range once and commits pages as the array grows. Growth
extends the buffer in place, so views and references into it stay valid:

```elisa
def main() -> i64:
    buf: mutable darray[i64] = [41]
    first: i64& = &buf[0]
    for index in 0..<4096 |buf|:
        buf.push(1)
    buf[0] <- 66
    return first
```

## Which arrays qualify

All of these must hold. Anything else leaves the array an ordinary relocatable
darray, and the stale-view check applies as usual.

- The array is declared once, at the top level of the function, as
  `mutable darray[T]` with a scalar `T`, and is initialized with a list literal.
- A view or reference is taken from it: a slice or `&array[i]`.
- It is never copied into another darray, and is not itself a copy of one. A
  copy shares the original's buffer but grows in its own arena, so the shared
  base could move under a view of either.
- Every other mention is an indexed read or write, `.count`/`.len`, `push`,
  `clear`, a `for` source, or a by-value call argument.
- No view of it can leave the function. The function returns a scalar or
  nothing, and a value derived from the array is only bound to a local, assigned
  to a scalar local or to an element of the array, or passed to a plain
  function. It is never passed to a method of another receiver.
- The target has 64-bit pointers. Smaller targets cannot spare the address
  range.

The arena is freed when the function returns. Exhausting the reservation is a
run-time panic; the array is never relocated.

The rule lives in `src/parser/ast/ast_stable_base_darrays.elisa` and
`src/parser/ast/ast_stable_base_escape.elisa`. The storage-view check and the
backend (`src/backend/memory_management/codegen_stable_base.elisa`) both call it, so a view is
accepted exactly where the array is given that arena.
