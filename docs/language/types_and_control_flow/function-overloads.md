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

## Numbers that fit several parameters

An argument goes to the parameter of its own type where there is one. Otherwise:

- A literal, such as `7`, `-7`, `1 + 2` or `1 if ready else 0`, counts as an `i64`,
  or as a `u64` when no `i64` holds it. A literal with a fraction counts as an `f64`.
- An argument that has a type of its own decides before a literal does. With a `rate: f32`,
  `larger(1, rate)` goes to `larger(f32, f32)` rather than `larger(usize, usize)`. Elisa-core
  takes the function for the first argument, and drops the fraction of `rate`.
- A number of no parameter's type goes to the closest parameter that holds each of its values:
  first the narrowest wider one of its own form, then a wider integer with a sign for one without,
  then a float. An `i32` goes to an `i64` before an `f64`, and never to a `u64` or an `f32`.
  Elisa-core looks at the first argument only, and cuts the others to the function it finds.

```elisa
def width(count: i64) -> i64:
    return 64

def width(count: u64) -> i64:
    return 65

def main() -> i64:
    small: u8 = 7
    return width(-3) + width(small)    # width(i64), then width(u64)
```

The compiler refuses a call that still fits two functions equally well, and one whose numbers
every function would change, such as an `f32` beside a `usize` for `larger(usize, usize)` and
`larger(f32, f32)`. Convert the number to the type that is meant. A call that fits none
of them is refused too: the message names the arguments that the closest function does not
take, and a second one lists how the functions of that name are declared.

## Texts that fit several parameters

A text written in the call, `size("abcd")`, fits a `sview`, a `view[u8]`, a `cstr` and a `u8&`.
Where several functions take one of these, the call goes to the first of them in that order, and
never to a function that takes a number or a truth value instead. A `sview` and a view know how
long the text is, while a `cstr` and an address end at the first zero byte:

```elisa
def size(text: sview) -> i64: text.len.i64()

def size(text: cstr) -> i64: 0

def main() -> i64:
    size("ab\0cd")      # size(sview): 5, with the zero byte
```

A variable goes to the function for its own type: one of the type `cstr` to `size(cstr)`.

This differs from the bootstrap compiler, Elisa-core, on purpose, and neither compiler gives a
message. Elisa-core takes a `u8&` or a `view[u8]` before a `cstr` or a `sview`, and of two that are
left the function that is declared first.

A name for such a text, as in `text = "abcd"` or `for text in ["abcd"]:`, is a `static u8&`. It fits
only a parameter for an address. A call for which no function has one is refused:

```elisa
def size(text: sview) -> i64: text.len.i64()

def size(number: i64) -> i64: number

def main() -> i64:
    text = "abcd"
    size("abcd")        # size(sview)
    size(text)          # refused: expects sview, got static u8&
```

## Several generic functions

Generic functions of one module may share a name as well. A call runs the one whose parameters take
the arguments, whether the call writes the types, as in `taken[Pear](pear, 4)`, or leaves them to
the arguments. Which one is declared first decides nothing:

```elisa
def taken[T](value: T&, count: i32) -> i64:
    return 1

def taken[T](value: T&, count: u32) -> i64:
    return 2

def main() -> i64:
    flag: bool = true
    count: u32 = 4
    return taken[bool](&flag, count) + taken(&flag, count)    # 2 + 2
```

A call that writes the types always runs a generic function, never a plain one of the same name.
The same holds for a function that can fail, wherever its `try` or `catch` stands.

Where several take the arguments, the first of these in which they differ decides:

1. A function that takes the numbers as they are comes before one that converts them.
2. One whose types all follow from the arguments comes before one that needs the type of the result.
3. One whose parameters have the very types of the arguments comes before another, such as one
   with an `i32?` for an `i32`. A text such as `"abc"` has the type of each parameter for texts.
4. Of two that convert a number, the one with the closer type runs, and of two that take a text the
   first in the order of the previous section. One such as `T` or `view[T]` comes after these.
5. One that says more about the first parameter in which they differ runs: `Box[T]&` before `T&`.
6. One that may change an argument, `mutable Box[T]&`, runs before one that only reads it.

A function that may change an argument takes no part where the caller may not change that argument.
So a call with a `Box` that is not mutable runs the function that reads it, and a call with a mutable
one runs the function that changes it.

The compiler refuses a call that still fits two functions equally well, and names both. It does the
same where only the right to change an argument tells them apart and it cannot see that right, as for
the variable of a loop or the result of another call.
Elisa-core compares the first parameters and the number of arguments only, and otherwise takes the
function that is declared first.

## A generic function beside a plain one

A generic function and a plain one may share a name too. The plain one runs when its
parameters have the types of the arguments. Where a number would have to be converted for it,
the first parameters decide, as in Elisa-core: the plain function runs if its first parameter
has the type of the first argument and that of the generic one is open, such as `T` or
`darray[T]`. Otherwise the generic function runs, which takes the number as it is, or two numbers
of different types as the one that holds both: `min(small, count)` of an `i32` and an `i64` is an
`i64`. A written number has any number type that can hold it, so it needs no conversion: one with
a fraction is never given to an integer, nor one below zero to a type without a sign. As a first
argument it decides nothing: with a `count: i64`, `max(1, count)` runs the generic `max` of the
standard library. Elisa-core runs its `max(usize, usize)`, which takes a negative count for a
large one. A fraction with only written numbers beside it is an `f64`, so `largest(1.5, 2.5)`
runs a generic `largest` rather than one of two `f32`.

```elisa
def shown[T](value: T) -> i64:
    return 100

def shown(value: i64) -> i64:
    return 1

def placed[T](first: T, second: T) -> i64:
    return 100

def placed(first: i64, second: usize) -> i64:
    return 1

def main() -> i64:
    count: i64 = 7
    half: f64 = 1.5
    shown(count) + shown(half) + placed(count, count)    # 1 + 100 + 1
```

A method call chooses in the same way: `count.placed(count)` runs what `placed(count, count)` runs,
as a function, in a loop or under a `try`. Only where the functions are looked for differs, since a
method call sees those of every module it can name at once.

A function that does not take the arguments at all has no part in this, so the plain one also
runs where the generic one is for something else, such as `value[K, T](map: IndexMap[K, T]&,
index: usize)` beside `value(factor: i64, row: usize)`.

The standard library declares generic functions under many short names. A program that includes
it may have a function of the same name without knowing. So the compiler refuses a call that a
generic function of the library takes as it is, and the program's own function only after it
converts a number:

```elisa
include "std:collections.elisa"        # declares flags_mask[T](value: T)

def flags_mask(row: usize) -> u64:
    return 1000 + row.u64()

def main() -> i64:
    row: i64 = 2
    own: u64 = flags_mask(row.usize())          # the program's
    generic: u64 = flags_mask[i64](row)         # the library's
    return flags_mask(row).i64()                # refused
```

The message says where both are declared. Elisa-core accepts the call and runs the library's
function. It also compares only the number of arguments and the first parameters: it chooses
the plain `placed` even where the second argument is no number, and then refuses the call. A
generic function and a plain one with the same first parameter it refuses as declared twice.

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

The same holds for a method call, `value.keep(path)`: a function `keep` of a module that the call
neither is in nor imports takes no part, private or not. In a generic function with `Value: Kept`,
the call runs the `keep` that the type has for the protocol `Kept`, whatever other functions of
that name are in sight.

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
