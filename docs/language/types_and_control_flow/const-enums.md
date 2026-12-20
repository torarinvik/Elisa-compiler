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
