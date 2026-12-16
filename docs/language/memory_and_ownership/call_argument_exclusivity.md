# Call-argument exclusivity

A call may lend one piece of storage to several parameters only when none of
them writes it. A parameter that writes is the single writer of what its
argument names; every other parameter of the same call must name storage that
does not overlap it.

## What writes

- A `mutable T&` parameter writes the referent of its argument.
- A `mutable view[T]` parameter writes the elements its argument views.
- A reference parameter of a function value is taken as mutable, because the
  value may be any function of that type.

Every other reference or view parameter reads.

## What overlaps

Two arguments overlap when they name the same binding and neither path is
provably apart from the other. Different fields are apart, and so are
different literal indices. An index or slice that is not a literal may name any
element, so `swap(&values[i], &values[j])` and
`copy(values[0:half], values[half:count])` are refused.

```elisa
def copy_shifted(source: view[f32], target: mutable view[f32]) -> void:
    for index in 1..<source.len:
        target[index] <- source[index - 1]

def run(values: mutable view[f32], other: view[f32]) -> void:
    copy_shifted(other, values)     # two buffers
    copy_shifted(values, values)    # refused: `target` writes what `source` reads
```

Borrows are followed through reference locals, references returned by calls,
borrows stored in records, and views taken of a container. A call that lends a
global to a callee that writes the same global by name is refused as well.

The rule covers calls that resolve by name to a declared function, including
an instance of a generic function, and calls through a function value. A name
that several functions share is checked against each of them that takes that
many arguments, since any of them may be the one called.

## Opting out

When the parts are known to be apart but the compiler cannot see it, grant
`Unsafe.Alias` around the call. The caller then answers for the parts being
disjoint.

```elisa
can Unsafe.Alias:
    copy(values[0:half], values[half:count])
```

A single call can carry the grant itself: `copy(values[0:half],
values[half:count]) can Unsafe.Alias`.

## What the optimiser assumes

The compiler passes these guarantees to LLVM:

- a `mutable T&` parameter to a number is the only path to that number;
- a read-only `T&` parameter to a record points at a whole, aligned record
  that nothing writes during the call, so its fields are read once instead of
  after every store.

Functions exported to C or Python keep no such promise at their boundary,
since a foreign caller is not checked.

A program that lends storage that really does overlap, under `Unsafe.Alias`
or through pointer casts, and relies on the overlap, must be compiled with
`-fmay-alias`, which withdraws the promise for the whole unit. `-fnoalias`
names the default and is accepted for build lines that already pass it.

## Extern functions and built-in methods

An extern function is checked like a declared one, from the parameter types
in its declaration, even though it is not given the promise. Code that
means to pass one place twice, as `memmove` allows, says so with
`can Unsafe.Alias`.

`buffer.extend(source)` grows `buffer`, which may move it, and then reads
`source`. It is checked as a call that lends `buffer` to a writer and
`source` to a view, so `values.extend(values[0:2])` is rejected. The other
built-in methods take element values, which are copied before the receiver
changes.

## Limits of the check

A view that reaches a local through a call result, a field of a record
returned by a call, or a container element is not traced back to the
storage it views.
