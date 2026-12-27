# Returning a grown container

The darray methods `push`, `extend`, `reserve`, `resize`, `clear` and `truncate` change their
receiver in place. What such a call gives depends on who holds the receiver.

## A list that nobody else holds

The call gives the list itself where nobody else holds the receiver: the result by value of a
call, a list written out, a comprehension, a `clone()`, or a chain of these methods on one of them.

```elisa
def with_last(values: view[i64], last: i64) -> darray[i64]:
    [value * 2 for value in values].push(last)

receipt: darray[u8] = encode(prefix).push(10)
bounds: darray[f32] = [0.5, 1.5].push(highest)
grown: darray[i64] = kept.clone().extend(more).push(-1)
```

The list is made once, and each method changes that one. It lives and grows in the region of the
place that takes the result. A list written out and a comprehension have the element type of that
place, as they do without the call.

`try` guards the whole expression after it. Put the call that may raise an error in parentheses,
so that the list is there before it is changed: `(try rows()).push(last)`.

## A list with a name

A name, a field, an element or a reference still leads to the list afterwards, so there the call
gives a reference to it, `mutable darray[E]&`. A function declared `-> darray[E]` can't return
that, because two lists would share their elements:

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

The same applies when the reference is copied into a by-value initializer, also at the end of a
value block:

```elisa
copy: darray[u8] = room.bytes.push(10)   # error: variable "copy" expects darray[u8], got mutable darray[u8]&
target: darray[u8] =
    buffer: mutable darray[u8] = []
    buffer.resize(n)                     # error: the block's value is the reference
```

In a block, write `buffer <- buffer.resize(n)` and end the block with `buffer`. For a list of its
own beside `room.bytes`, change a clone: `room.bytes.clone().push(10)`.

Stage0 also refuses the calls on a list that nobody else holds. The compiler's own source, and the
files of the standard library that it includes, therefore give such a list a name first.

## Appending text

Use `dstr` for an owned, growable string, like C++ `std::string`. Use
`sview` for a borrowed range, like `std::string_view`. The view does
not own the storage or extend its lifetime. `dstr` is `darray[u8]` by
another name: each is accepted wherever the other is, and a string
literal starts either.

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
known <- known.extend([first, ...values, last])
```

The elements of a written list are evaluated from left to right before `known` changes. Room for
all of them is checked, and made, once; then they are stored behind the last element. No list of
their own is made, so this is cheaper than a `push` for each.

A spread, `...values`, adds each element of a list, a view or a fixed-size array at its place among
the others. With one in the list, all parts are still evaluated first, and room is made for each part
as it is added.

The elements of a comprehension are made at the end of `known` too, without a list of their own. Where
it goes over a range or a list and leaves nothing out, room for all of them is made once. With a
condition, or over anything else, `known` grows as it does for a `push`. Either way it costs no more
than the loop of pushes.

A comprehension is made as a list first and then copied where something in it might change `known`: a
call that is given `known`, a function held in a local or a field, or a value that a reference to a
list of the same type may be within. So are elements that end with their list, such as handles.

In both forms an element that reads `known` sees it as it was before, also when it has to grow. If
an element raises an error, `known` keeps the elements that it had.
