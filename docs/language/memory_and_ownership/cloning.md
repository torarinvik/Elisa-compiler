# Cloning values

`clone` makes an independent deep copy. It has three spellings:

```
copy = path.clone()                       # method: the type comes from `path`
copy = clone(path)                        # function: the same, as a call
copy: darray[u8] = clone[darray[u8]](path)  # explicit target type
```

All three read through a reference. With `path: darray[u8]&`, each gives an owned
`darray[u8]`, so you no longer have to copy element by element:

```
copy: darray[u8] = [path[item] for item in 0..<path.count]   # before
copy = path.clone()                                            # now
```

## A plain copy shares the elements

`second = first` copies a `darray` itself, which is an address, a count and a capacity. The
elements stay where they are, and both names hold them. That costs nothing and is right where
the new name takes over from the old one. It is no second array:

```elisa
first: darray[i64] = [1, 2]
second: mutable darray[i64] = first
second[0] <- 9
first[0]          # would read 9
```

The compiler refuses the last line and suggests `first.clone()`. The rule is the same for
the array in a field of a copied struct, for one that is taken out of a struct or a tuple
(`second = pair.items`) or built into one (`Series{items: first}`), for a write through
`&second` or by a method of `second`, and in the other direction, where `before = values` is
meant to keep what `values` was. It looks at the locals and parameters of one function, and
leaves a name alone that is bound twice or given a new value as a whole. Each array field is
judged by itself: `second.items <- first.items.clone()` ends the sharing of `items` alone.
Another field, `first.size`, and the length `first.count` may always be read, since each
copy holds them itself. A fixed array such as `i64[2]` holds its elements itself, so its
copy is a second array.

`second.clear()` does not end the sharing: the next `second.push(9)` writes the first element of
`first`. The same holds after `truncate`, `pop` and `resize`, and where both names push, since
either puts its element behind the ones they share. Reading `first` after such a push is refused. A push
through one name alone leaves the elements of the other as they were.

Lending a name to a function counts as what that function does to the array, by itself or in the
functions it calls in turn. A function that only pushes to `state.names` leaves `state.rows`
alone, so an array shared with `state.rows` may be read afterwards:

```elisa
index: mutable Index = Index{rows: source.rows, names: []}
add_names(&index)          # pushes to index.names, reads index.rows
source.rows[0]             # allowed
renumber(&index)           # assigns index.rows[0]
source.rows[0]             # refused
```

Functions are told apart by their names: where several have the name that is called, the array
counts as written if one of them writes it. A parameter that holds a function counts as one that
writes what it is lent with `&`.

## Constructing an owned array or string

Use the destination type as a constructor when the source is a fixed
array or a borrowed view. The constructor evaluates the source once and
uses the same allocation and ownership checks as a typed clone.

```elisa
bytes = darray[u8](try read_header())
owned = darray[u8](bytes[:])
message = dstr(text_view)
```

The copy belongs to the active region. A failed read propagates before
construction. A slice on its own continues to borrow the original storage.

## What can be cloned

- Scalars, `sview`, `cstr` and packed enum handles are copied as they are.
- `darray`, fixed arrays, optionals and error unions are copied element by element.
- Cloning a `view[T]` gives an owned `darray[T]`.
- **Structs and tuples clone automatically, field by field, when every field can be
  cloned.** No derive or protocol is needed.
- `affine` and `linear` values cannot be cloned, and neither can a struct that holds one. A
  copy would duplicate a unique owner. That holds for a field, an element and the result of a
  call as much as for a named value. To make a type uncopyable, declare it `affine`:

```
clone cannot clone Handle& into Handle in v1
```

- References, function values and value enums cannot be cloned yet.

## Names

`x.clone()` is the builtin unless something user-defined takes it: a field or method named
`clone`, an extension method, or a one-argument function `clone` whose parameter has the
receiver's type. A user function named `clone` also takes the plain spelling `clone(x)`. The
method spelling still reaches the builtin for receivers that function doesn't accept.

## Where the copy lives

A clone allocates, so like a container literal it takes its region from its destination (see
[where container literals and comprehensions allocate](container-literal-regions.md)). A
function that clones gets an automatic region.
