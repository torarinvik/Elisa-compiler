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

The compiler refuses a call that still fits two functions equally well. A call that fits none
of them is refused too: the message names the arguments that the closest function does not
take, and a second one lists how the functions of that name are declared.

## A function and an `extern` of one name

An `extern` takes part like a definition. Beside a function with other parameters it is an
overload, and a call picks one by its arguments:

```elisa
include "std:elisacore_bigint.elisa"        # defines pow(BigInt, u64)

extern pow(base: f64, exponent: f64) -> f64

def main() -> i32 can[Abort.Panic, Memory.Allocate]:
    whole: BigInt = pow(BigInt(3), 4)       # the function of the standard library
    root: f64 = pow(2.0, 0.5)               # C's pow
    0 if whole == 81 and root > 1.41 else 1
```

Beside a function with the same parameters it only declares that function, and calls reach the
definition. The results must then agree, or the compiler refuses the pair with `extern function
"pow" declaration does not match implementation`. An `extern` in a module declares a function
of the top level in the same way. To reach C's function from there all the same, give the
`extern` another name with `@link_name("pow")`.

What a reference refers to counts too: `extern frexp(value: f64, exponent: mutable i32&) -> f64`
is an overload beside `def frexp(value: f64, exponent: mutable u8&) -> f64`.

A bare call picks among the functions of one module only, the first of these that has any of
that name: the module the call is in, the top level, the modules around it from the inside
out, and then its [imports](imports.md). An `extern` in a module's private part is found like
any other function there, and a function of a module that the call neither is in nor imports
takes no part, whatever its parameters are.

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

## Labels

An argument may be written with the name of its parameter. Labelled arguments come after those
without a label, in any order, and may leave out a parameter that has a default:

```elisa
def filled(box: Box&, count: i64, value: f64 = 2.5) -> f64: ...

filled(box, value: 1.5, count: 3)
box.filled(value: 1.5, count: 3)    # the same call
box.filled(count: 3)                # value is 2.5
```

This holds for plain and generic functions alike. A label that names no parameter, a parameter
given twice, one without a default that is left out, and an argument without a label after a
labelled one are refused. The methods every array has, such as `push` and `extend`, take no
labels.
