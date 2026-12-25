# What is not declared `mutable` is not changed

A local, a parameter, a global, a name from a pattern or a loop, and a field keep their value unless
they are declared `mutable`. The compiler names every change of one that is not, where it is asked
to: `-Wundeclared-change` warns, and `-Werror=undeclared-change` refuses.

```elisa
struct Thing:
    name: i64
    count: mutable i64

def change(all: view[mutable Thing&]) -> void:
    all[0].count <- 1
    all[0].name <- 9          # error: `name` is not declared mutable

    room: i64[2] = [1, 2]
    room[0] <- 2              # error: `room` is not declared mutable
```

```
cannot change "room", which is declared on line 9 without `mutable`; write `room: mutable i64[2]` there
cannot change "name", a field of "Thing" that is not declared `mutable`; write `name: mutable i64` in "Thing"
```

It does not matter how the change is written: a store or a compound store to the name, to an element,
a slice or a field of it however deep, a method that writes, giving it to a function, a function
value or an `extern` that writes, or taking a `mutable` reference or view of it, for a
local, a field, an argument or a result.

A collection given by value shares its elements with the parameter that takes it, also inside a
struct, a tuple or an optional. So giving one to a `mutable` parameter changes it:

```elisa
def clear_first(room: mutable darray[i64]) -> void:
    room[0] <- 0

numbers: darray[i64] = [1, 2]
clear_first(numbers)              # error: `numbers` is not declared mutable
clear_first(numbers.clone())      # a value of the call's own
```

A fixed array is copied, and so is a struct that holds only such values. An enum can only be replaced
as a whole: the names that a pattern gives to what it holds are not mutable.

A copy that is declared `mutable`, or by a loop's header, shares its elements in the same way. The
first change of them through the copy is named, and not the copy itself, which may be given other
elements as a whole:

```elisa
start: darray[i64] = [1, 2]
kept: darray[i64] = [3, 4]
longer: darray[i64] =
    for value in kept |joined: darray[i64] = start| -> joined:
        joined.push(value)           # error: `joined` shares its elements with `start`
copy: mutable darray[i64] = start
copy <- [value + 1 for value in copy]   # elements of its own
copy[0] <- 9
```

Either `start` is declared `mutable`, or the copy begins with `start.clone()`. A push counts as a
change although the original keeps its length: two copies of one list write to the same free places
behind it. Where two calls do so and the first result is read afterwards, that is refused also of a
`mutable` list ([continued-lists.md](continued-lists.md)).

A reference or a view leads out of the name that holds it. What it leads to may be changed where its
own type says so: `all: view[mutable Thing&]` needs no `mutable` of its own, but the field does.

The element name of a loop holds a copy and is not `mutable` by itself. What is changed in the copy
alone is lost, and what the copy shares with the original is changed there too; the message says
which it is. `for mutable row in rows:` changes the elements in place.

```elisa
for row in rows:
    row.push(7)          # lost: the copy has a length of its own
    row.count <- 0       # lost
    row[0] <- 9          # reaches `rows`
```

A name that a loop's header declares is mutable in the loop without the word:

```elisa
total: i64 = for value in values |total: i64 = 0| -> total:
    total <- total + value
```

A name that the header only takes in, as `|room|`, is declared further out and needs the word there.

A build prints the warnings as a check does. No warning is no proof that nothing undeclared is
changed. The compiler says nothing of these:

- A copy that is made inside something else, as in `Shelf{rows: room}`, or that a block, a pattern
  or a tuple gives.
- A collection given by value to a function value whose parameter is `mutable`.
- A field that is not declared `mutable`, given to a handler: `with Handler(one.room)`.
- Memory reached through a cast address, as in `(&room).cast[mutable void&]`.
- A name whose type the compiler does not know.

Checked by `undeclared_changes_smoke.sh` in `test/parity/ownership_and_borrowing/view_access/`.
