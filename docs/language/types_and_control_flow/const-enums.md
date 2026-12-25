# Const enums and their values

A `const enum` names a set of integer values. Each member has the next value after
the one before it, starting at 0, unless it gives its own:

```elisa
const enum Signal of u8:
    Given = 1
    Seldom = 2
    Stale = 5
```

`of` names the storage type, which must be an integer type. Without `of`, a const
enum is stored in the narrowest integer that holds every member's value, unsigned
unless a value is negative: `Low = 2` and `High = 9` fit in four unsigned bits.

## From a member to its value

A conversion to an integer type reads a member's value: `Signal.Stale.u8()` is 5 and
`Signal.Stale.i64()` is 5.

## From a value to a member

`Kind.from_value(raw)` returns the member of `Kind` whose value is `raw`, or `null`
when no member has that value. It refuses the gaps of a sparse enum and values past
either end, so its result is an optional that must be unwrapped:

```elisa
def signal_or_given(raw: u8) -> Signal:
    get Signal.from_value(raw) else Signal.Given
```

`raw` has the storage type, or `i64` when the enum names none. The enum may be
named through its module, as in `Native::Signal.from_value(raw)`, and must be
declared before the call. When several const enums share a name and differ in
their members, name the one meant through its module.

The other direction, `raw.Signal()`, does not check its operand: it reinterprets the
integer as the enum, whether or not a member has that value. Use it only where the
value is known to be a member, and `from_value` everywhere else.

## Operators

The members of an enum have no arithmetic, although those of a const enum have numbers: the sum of two
members is seldom a member. Only `==` and `!=` work on their own. Any other operator is an error
until the program gives it to the enum, by an `impl` of its protocol from `std:operators.elisa`:

```elisa
include "std:operators.elisa"

const enum Access of u8:
    Nothing = 0
    Read = 1
    Write = 2
    Both = 3

impl BitOr for Access:
    def __or__(self: Access, other: Access) -> Access:
        get Access.from_value(self.u8() | other.u8()) else Access.Both

def may_change(access: Access) -> bool:
    (access | Access.Read) == Access.Both
```

`access |= Access.Read` then works as well, and `Access` may stand for a type parameter with the bound
`BitOr`. This holds for every enum, also one whose variants have fields. An operand of another type
is a function of its own, such as `def __add__(self: Tone, other: i64) -> Tone`. An enum with its own
`impl Eq` is compared by that.

A range asks where a member stands in the enum and needs no operator: `kind in {Tone.Low..=Tone.High}` holds
for both bounds and what lies between them, in the order of the declaration or, in a const enum, of the
numbers. Functions that order their arguments with `<`, such as
`max` and `clamp` of the standard library, need the enum's own `impl Ord`.

To calculate with the number of a member, convert it: `Tone.High.i64() - Tone.Low.i64()`. For a set of
flags that are set one by one, `Flags[Access]` of `std:collections.elisa` holds any combination, while
a value of `Access` always is one of its members.

A constant is computed while compiling and calls no method, so an operator that the program declares is
refused there. Write the value out, or calculate with the numbers.
