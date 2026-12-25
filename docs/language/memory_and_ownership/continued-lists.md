# Two calls that go on in one list

Copying a `darray` copies its header. The elements stay where they are, and the free places behind
them belong to every copy. A function that takes a list by value can so go on in the caller's list and
hand it back, which threads the value without a cost:

```elisa
def digits(text: mutable darray[u8], value: u64) -> darray[u8]:
    written: mutable darray[u8] = digits(text, value / 10) if value >= 10 else text
    written.push((48 + value % 10).u8())
    written

name <- digits(name, 12)
name <- digits(name, 34)
```

Going on from one list twice writes over what the first call put there. The read of the first result
is refused:

```elisa
first = digits(prefix, 12)
second = digits(prefix, 34)
first[prefix.count]           # error: reads a 3
```

```
"first" goes on in the list of "prefix", which "digits" was given on line 1; "digits" at main.elisa:2:17-23 goes on in the same list and writes over what "first" holds; clone() the list for one of the two, `prefix.clone()`
```

It is no error to go on twice where the first result is not read again. The list may be a field of what
is given (`name.text`) and lie in a field, or in one part of a tuple, of what is handed back. The second
change may be a call or a method that writes behind the list, as `prefix.push(1)`.

The compiler refuses only what it is certain of: both calls and the read lie on one way through the
function, and the called function puts something behind its list and hands that list back on every way
through it. A branch, a loop, an earlier return or a parameter that holds several lists leaves it open.
There it warns. `-Werror=continued-list` refuses, and `-Wno-continued-list` says nothing.

Nothing is said of these:

- A list that is written out as empty, which has no places to share. An empty list that comes from
  elsewhere counts like any other.
- The length `first.count`, which every copy holds for itself.
- A list that a third name holds, as in `kept = first` or `other = prefix`.
- A call of a function value, a protocol's method or an `extern`, whose body is not known.
- A list that is given or handed back by reference, and one read only inside a lambda.

Checked by `continued_lists_smoke.sh` in `test/parity/ownership_and_borrowing/view_access/`. What is
changed without being declared `mutable` is told in [undeclared-changes.md](undeclared-changes.md).
