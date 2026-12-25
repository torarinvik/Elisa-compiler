# Returning a grown container

The in-place darray methods `push`, `extend`, `reserve`, `resize`, `clear` and `truncate`
change their receiver and yield it as a reference, `mutable darray[E]&`. They don't yield a
new value.

That reference can't be returned from a function declared `-> darray[E]`, because doing so
would copy the value out of a reference:

```elisa
def finish(queue: mutable darray[u8]) -> darray[u8]:
    return queue.push(0)      # error: return type expects darray[u8], got mutable darray[u8]&
```

Thread the change through the binding instead, then return the binding:

```elisa
def finish(queue: mutable darray[u8]) -> darray[u8]:
    queue <- queue.push(0)
    return queue
```

The same applies when the reference is copied into a by-value initializer. That includes a call
on another call's result and a value block that ends in the in-place call:

```elisa
receipt: darray[u8] = encode(prefix).push(10)   # error: variable "receipt" expects darray[u8], got mutable darray[u8]&
target: darray[u8] =
    buffer: mutable darray[u8] = []
    buffer.resize(n)                             # error: the block's value is the reference
```

Bind the value first, then thread it: `receipt: mutable darray[u8] = encode(prefix)`, then
`receipt <- receipt.push(10)`. In a block, write `buffer <- buffer.resize(n)` and end the block
with `buffer`.

Both compilers reject these forms at check time. Regression fixture:
`test/parity/regions_and_memory/escapes_and_growth/grown_return_smoke.sh`.

## Appending text

Use `dstr` for an owned, growable string, like C++ `std::string`. Use
`sview` for a borrowed range, like `std::string_view`. The view does
not own the storage or extend its lifetime.

A string literal on the right of `+=` appends its UTF-8 bytes in one `extend` operation. Embedded
zero bytes count toward the length. No terminator is appended.

```elisa
def greeting() -> dstr can[Memory.Allocate, Abort.Panic]:
    message: mutable dstr = ""
    message += "Hello"
    message += "!"
    message
```

An empty string starts with zero capacity and allocates on first growth.
Use `darray[u8]` for binary data. Both types accept `buffer += "abc"`
and `buffer <- buffer.extend("abc")`. To append a borrowed `sview`,
use `buffer <- buffer.extend(part)`. A single byte still appends one
element. Take any views needed afterward from the updated buffer because
growth can move its storage.

## Adding several elements at once

`extend` takes the elements written out, and a comprehension over a range or a list:

```elisa
known <- known.extend([first, second, third])
known <- known.extend([value * 2 for value in values])
```

The elements of a written list are evaluated from left to right before `known` changes. Room for
all of them is checked, and made, once; then they are stored behind the last element. No list of
their own is made, so this is cheaper than a `push` for each.

The elements of a comprehension are made at the end of `known` too, without a list of their own. Where
it goes over a range or a list and leaves nothing out, room for all of them is made once. With a
condition, or over anything else, `known` grows as it does for a `push`. Either way it costs no more
than the loop of pushes.

A comprehension is made as a list first and then copied where something in it might change `known`: a
call that is given `known`, a function held in a local or a field, or a value that a reference to a
list of the same type may be within. So are elements that end with their list, such as handles.

In both forms an element that reads `known` sees it as it was before, also when it has to grow. If
an element raises an error, `known` keeps the elements that it had.
