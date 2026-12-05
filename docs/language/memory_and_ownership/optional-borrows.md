# Optional borrows (`T&?`)

An optional borrow is a reference that may be null. It is a nullable pointer, so it costs
nothing over a plain borrow. Use it for an output a caller may or may not want, instead of a
`bool` flag plus a dummy buffer.

```elisa
def enqueue(value: usize, edges: mutable darray[usize]&?) -> void can[Memory.Allocate]:
    if edges is e:
        e.push(value)

def main() -> i32 can[Memory.Allocate]:
    buffer: mutable darray[usize] = []
    enqueue(3, &buffer)   # records the edge
    enqueue(4, null)      # nothing to record
    0
```

## Spelling

`T&?` is an optional borrow: maybe a reference to a `T`. The suffixes read left to right, so
`mutable darray[usize]&?` is a mutable borrow of a `darray[usize]`, which may be absent.

`T?&` is rejected. Both compilers report:

```text
`?&` is not a type suffix: write `&?` for an optional borrow (`T&?`, a reference that may be null)
```

### A reference to an optional cell: `(T?)&`

Sometimes you want the opposite: a reference that is always there, to a place that holds an
optional value. Write it with parentheses, `(T?)&`. The parentheses make the order explicit:
first `T?`, an optional `T`, then `&`, a borrow of it.

```elisa
struct Ledger:
    count: i64

global mutable ledger: Ledger? = null

def maybe_count(value: Ledger&?) -> i64:     # the reference may be null
    if value is present:
        return present.count
    return 0

def cell_is_set(cell: (Ledger?)&) -> bool:   # the reference is never null; the value may be
    return cell != null
```

`maybe_count` receives either a pointer to a `Ledger` or nothing. `cell_is_set` always
receives a pointer, to storage such as the global `ledger` above, and that storage may hold no
value.

## Using one

An optional borrow is used only after narrowing. There is no implicit unwrap: `edges.count` on
an unnarrowed `edges` is an error ("field access requires proven non-null reference").

Narrow with either spelling:

- `if edges is e:` binds `e` for the `then` block.
- `e = get edges else return` binds `e` for the rest of the block. A written type works too:
  `e: mutable darray[usize]& = get edges else return`.

Inside, `e` is an ordinary borrow under the normal borrow rules.

Pass `&buffer` or `null` at the call site. An optional borrow can also be forwarded unchanged
to another function that takes one.

## Growth and regions

Growing a container through a narrowed optional borrow (`e.push(x)`) allocates in the
**caller's** region, exactly as `edges.push(x)` does through a plain `mutable darray[T]&`
parameter. The compiler threads the caller's region into the function for you.

A call that passes `null` for every argument tied to that region grows nothing, so the
region binds to the program-lifetime region and the call needs no region of its own.

The plain borrow's escape rules apply unchanged:

- Returning an optional borrow of a local is rejected.
- Storing a forwarded optional borrow into longer-lived storage is rejected.
- Pushing a locally built container into the caller's container through `e` is rejected, as
  it is through `T&`.

A typed reference alias of a borrow parameter (`alias: mutable darray[usize]& = edges`) names
the same container, so growth through it also lands in the caller's region.

## Struct fields and returns

`T&?` is accepted as a struct field and as a return type, as `T&` is. Existing code relies on
both: the C-library bindings return nullable handles (`-> void&?`), and `arena_dict_get_mut`
returns `mutable T&?`. They are checked by the same escape rules as `T&`.

Regression fixture: `test/repro/ownership_and_borrowing/references_and_optionals/optional_borrow_growth.elisa`, run by
`test/parity/ownership_and_borrowing/references_and_nullability/optional_borrow_smoke.sh`.
