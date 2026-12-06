# Where a type's name can be used

A type declared inside a module can be named by itself, `Work`, only where that name is in
scope:

- in the module that declares it, and in every module inside that one;
- anywhere a `using Schedule::Work` brings it in, from the module the `using` is written in
  and every module inside that one.

Everywhere else the type is named through its module: `Schedule::Work`. A type declared at the
top of the file is in scope everywhere. When a declaration and an import both supply the same
name, the declaration on the way out wins; [imports.md](imports.md) gives the full order.

```elisa
module Schedule:
    public:
        const enum Work of u32:
            Forward = 0
            Feedback = 1

        def kind_of(number: u32) -> Work:
            number.Work()

using Schedule::Work

def is_feedback(number: u32) -> bool:
    number.Work() == Work.Feedback
```

## Converting a number by a type's name

`number.Work()` converts `number` to the type `Work`, and follows the same rule. Without the
`using` above, the top of the file is outside `Schedule`, so `.Work` there is read as a field
of the `u32`, which has none, and the conversion is refused:

```
field access requires struct type, got u32
```

## Two modules with a type of the same name

A `using` picks one module's declaration even where another module declares a type of the same
name. Below, `Inversion` is Rounds' struct in the parameter, the return type and the struct
literal; Layout's enum is still reached through its path, `Layout::Inversion`.

```elisa
module Layout:
    public:
        enum Inversion:
            Failed
            Inverted

module Rounds:
    public:
        struct Inversion:
            correction: f32
            block: u32

using Rounds::Inversion

def make(block: u32) -> Inversion:
    Inversion{correction: 1.0, block: block}

def block_of(inversion: Inversion) -> u32:
    inversion.block
```
