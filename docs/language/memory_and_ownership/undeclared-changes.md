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
value or an `extern` that writes, or taking a `mutable` reference or view of it.

A reference or a view leads out of the name that holds it. What it leads to may be changed where its
own type says so: `all: view[mutable Thing&]` needs no `mutable` of its own, but the field does.

A name that a loop's header declares is mutable in the loop without the word:

```elisa
total: i64 = for value in values |total: i64 = 0| -> total:
    total <- total + value
```

A name that the header only takes in, as `|room|`, is declared further out and needs the word there.

Not covered: memory reached through a cast address, as in `(&room).cast[mutable void&]`, and the
elements of an array given by value to a parameter `mutable darray[T]`, which shares them.

Checked by `undeclared_changes_smoke.sh` in `test/parity/ownership_and_borrowing/view_access/`.
