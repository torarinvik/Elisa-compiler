# Where a type's name can be used

A type declared inside a module can be named by itself, `Work`, only where that name is in
scope:

- in the module that declares it, and in every module inside that one;
- anywhere a `using Schedule::Work` brings it in, from the module the `using` is written in
  and every module inside that one.

Everywhere else the type is named through its module: `Schedule::Work`. A type declared at the
top of the file is in scope everywhere.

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
