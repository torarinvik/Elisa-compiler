# Which declaration a name means when imports are involved

A name such as `Mode` can be declared in several places and also brought in by imports:

- `using Source::Mode` is a **selective import**: it brings in the one name `Mode`.
- `using Source` is a **wildcard import**: it brings in every public name of `Source`.

A local variable or a generic parameter of the name comes before all of these: inside
`def total[Size: usize]`, `Size` is the parameter, whatever constants or globals are called
`Size`. A qualified name such as `Other::Size` always means the declaration in that module.

When code uses the bare name, it is looked up in this order. The first step that finds the
name decides; later steps are not consulted.

1. **Declarations on the way out.** First the module the code is in, then each module around
   it, then the top of the file. The nearest declaration wins.
2. **A selective import.** Only when no declaration in step 1 has the name.
3. **A wildcard import.** Only when no declaration and no selective import has the name.

An import counts in the module it is written in and in every module inside it. Two visible
imports of the same kind that supply different declarations are an error, however far out
each is written: two wildcard imports that both supply `Mode`, or two selective imports of
`Mode` from different modules, are refused as ambiguous.

The order is the same wherever the name is used: as a value, as a type, and in a default
argument. A default argument is read in the module where its function is declared, not where
the function is called.

Constants and types share this order. Where a module declares `const Shape` and the top of the file
`enum Shape`, `Shape.member` reads the constant inside that module and names a variant everywhere else.

```elisa
module Colors:
    public:
        const enum Mode of i64:
            High = 33

module Sizes:
    public:
        const enum Mode of i64:
            High = 44

const enum Mode of i64:
    High = 55

module Painter:
    using Colors::Mode   # selective import
    using Sizes          # wildcard import

    # The top-level `Mode` is a declaration on the way out from Painter, so it wins over
    # both imports: this returns 55.
    def level(value: i64 = Mode.High.i64()) -> i64:
        value
```

Without the top-level `Mode`, the selective import would win and `level()` would return 33.
Without that too, the wildcard import would give 44.

Imports can also go through a module alias; see [module-aliases.md](module-aliases.md).

## Method calls

A method call such as `value.visit()` looks for a function named `visit` in all the places
above at once: the modules around the code, the top of the file and both kinds of import. The
function whose first parameter fits the receiver most closely is called, wherever it was found:

- A function that takes the receiver's own type comes before a generic one. The exception is
  one at the top of the file: a generic function of the module the code is in comes before it.
- What the receiver's type has for a protocol, as in `impl Kept for Pear:`, is written for that type
  and comes before a generic function too, in whatever module either of them stands. A bare call,
  `visit(value)`, runs the same function here. Where a function that is not generic takes the same
  arguments, neither says more, and both ways of writing the call are refused with the places of both.
- Of two generic functions, the one that says more about the receiver comes first: `Box[T]`
  before `T`.

Two modules that supply equally close functions are an error, as for two imports of the same
kind above. A module that the code neither sits in nor imports supplies nothing.

A function that can fail is found the same way, so `try value.pick() else 0` and
`catch value.pick():` handle the errors of the function that `value.pick()` reaches.
