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
