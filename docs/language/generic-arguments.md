# How many generic arguments a struct takes

A struct can declare parameters in brackets after its name. Every type that names the struct
with brackets must then give one argument for each parameter, in the same order:

- a type parameter, `struct Box[T]`, takes a type: `Box[u32]`;
- a region parameter, `struct Holder[@r, T]`, takes a region;
- a value parameter, `struct Grid[N: usize]`, takes a value;
- a struct with named states, `struct Door[state Open | Closed]`, takes one state: `Door[Open]`.

A type that gives another number of arguments is refused, and the message says how many the
struct takes. It says "type arguments" when every parameter is a type parameter and
"generic arguments" otherwise:

```elisa
struct Box[T]:
    value: T

struct Place:
    row: u32

def first(box: Box[u32, u32]) -> u32:      # type "Box" expects 1 type arguments, got 2
    0

def second(place: Place[u32]) -> u32:      # type "Place" expects 0 generic arguments, got 1
    0
```

A struct reached through its module is quoted as the type writes it: `Shapes::Boxed[u32, u32]`
is refused as `type "Shapes::Boxed" expects 1 type arguments, got 2`.

## Brackets that make an array

A struct without parameters has nothing for a bracket to be an argument of. Followed by one
length, it is a fixed-size array of that struct, as `u32[4]` is an array of `u32`. The length
can be:

- an integer, `Place[3]`;
- an integer constant, `Place[COUNT]`, or one reached through its module,
  `Commands::Place[Commands::ARGUMENTS]`;
- a value parameter of the function or struct the type is written in, such as `N` in
  `def first[N: usize](places: Place[N]&)` or in `struct Ring[N: usize]`.

```elisa
const COUNT: usize = 3

struct Place:
    row: u32

def total(places: Place[COUNT]) -> u32:    # three places
    places[0].row + places[1].row + places[2].row

def first[N: usize](places: Place[N]&) -> u32:    # N places
    places[0].row
```

A type parameter is not a length: inside `def copy[T](place: Place[T])`, `Place[T]` gives
`Place` one argument and is refused.

A struct that does declare parameters reads its brackets as arguments, so `Pair[COUNT]` for a
two-parameter `Pair` is refused as one argument where two are needed.

The check runs wherever a type is written: parameters, return types, locals (those declared
inside a block assignment's block or a branch of a multi-line `if` or `match` value included),
constants, struct fields and enum payloads.
