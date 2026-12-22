# Functions that share a name

Two functions in the same module may share a name when their parameter types differ. A call
picks the one whose parameter types fit its arguments:

```elisa
def load(code: i64) -> i64:
    return code

def load(text: sview) -> i64:
    return 0

def main() -> i64:
    return load(1) + load("one")    # load(i64), then load(sview)
```

## Integers that fit several parameters

An argument goes to the parameter of its own type where there is one. Otherwise:

- A literal, such as `7`, `-7`, `1 + 2` or `1 if ready else 0`, counts as an `i64`,
  or as a `u64` when no `i64` holds it. A literal with a fraction counts as an `f64`.
- A variable of a narrower type goes to the narrowest wider parameter of its own signedness, so
  no value is lost.

```elisa
def width(count: i64) -> i64:
    return 64

def width(count: u64) -> i64:
    return 65

def main() -> i64:
    small: u8 = 7
    return width(-3) + width(small)    # width(i64), then width(u64)
```

The compiler refuses a call that still fits two functions equally well.

## Parameter names alone do not make a different function

Two functions that differ only in what their parameters are called are the same function
written twice. The compiler refuses the second one as a duplicate declaration:

```elisa
def named_load(code: i64) -> i64:
    return code

def named_load(value: i64) -> i64:    # duplicate declaration "named_load"
    return value
```

The reason is that a call cannot tell them apart by type. `named_load(1)` fits both equally
well, so the program would depend on which one the compiler happened to pick. Writing the
argument's name, as in `named_load(value: 1)`, does not change this: the name only says which
parameter an argument goes to. It does not choose between functions.

To keep both, give them different names, such as `load_code` and `load_value`, or make their
parameter types differ.
