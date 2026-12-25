# Matching a caught error

`catch` can name each variant in an arm of its own, or bind the error to a name with `error NAME:`.
`match` over that name tells the variants apart. Where a function can fail with the errors of several
families, each arm writes its variant with the family it comes from:

```elisa
error Reading:
    Missing
    Short(length: i64)

error Parsing:
    Unknown(place: i64)

def number_in(place: i64) -> i64 error[Reading, Parsing]:
    raise Reading.Missing if place < 0
    raise Reading.Short(place) if place < 4
    raise Parsing.Unknown(place) if place > 90
    place

def told(place: i64) -> i64:
    catch number_in(place):
        number: number
        error reason:
            match reason:
                Reading.Missing: 100
                Reading.Short(length): 200 + length
                Parsing.Unknown(position): 300 + position
```

An arm binds the fields of its variant by position, and `_` leaves one out. Variants of different
families can share an arm that binds nothing, `Reading.Missing | Parsing.Unknown(_):`. A variant of a
family that the error does not have is refused.

## An arm for a whole family

`Family name:` takes every variant of that family that no earlier arm took. Its name is a value of the
family alone, so it can be handed to a function that takes a `Reading` or matched further:

```elisa
def told(place: i64) -> i64:
    catch number_in(place):
        number: number
        Reading first: reading_code(first)
        Parsing.Unknown(position): 300 + position
```

`error Family:` takes the same errors without a name for them:

```elisa
def exit_code(place: i64) -> i64:
    catch number_in(place):
        _: 0
        Reading.Missing: 1
        error Reading: 2
        error Parsing: 3
```

The name decides which arm it is. Where it is a family that can be named there, declared around the
`catch` or imported, or is written with its module, as in `error Files::Reading:`, the arm takes that
family. Any other name, as in `error reason:`, is a new one for whatever error is left.

An arm that can take nothing any more is refused: one for a variant whose family has had its arm, one
for a family whose variants all have, and any after `error reason:`. So is an arm for a family that the
call cannot raise. A last `error reason:` may stand although nothing is left for it.

These arms stand in a `catch` as above, or in a `match` over the error. An enum hierarchy has the same
arm for each of its categories. A `match` over a caught error names every variant, or its family, or
ends with `_:`; one that leaves an error out is refused and the message names it.

`reason is Reading.Short(length)` tests for a single variant. `reason is Reading` is refused, since a
whole family is told apart with an arm.

## Which errors a call may raise

A `catch`, a `match`, an `is` and a `try` count with the errors of the function that the call runs,
whatever else has its name. `checked[i64](1, n)` is judged like `checked(1, n)`, `value.name(x)` by the
method for the type of `value`, or by the function that its field `name` holds, and
`Effect.operation(x)` by what the operation declares in its effect.

A name in `error[..]` may be an error set, another name for one (`type Trouble = Provider::Fault`), a
single variant where only one set has it (`error[Low, High]`), or an `errorset` parameter, which stands
for the errors of the function that the call is given. The errors to handle are those it means.

`match f(x):` and `f(x) is Variant` have no place for an error, so both are refused where `f` may raise.
Write `match try f(x):`, `catch f(x):`, or give the value a name with `try` first.

Where the compiler cannot tell which errors a `catch` has to handle, it asks for an arm `error reason:` and
says that the gap is its own.

`test/parity/error_handling/catch_arms/match_error_families_smoke.sh` runs such matches as a statement
and as a value, and whole families as well;
`test/parity/error_handling/whole_error_sets/error_set_arms_smoke.sh` runs the arms for a whole family.
`test/parity/error_handling/error_sets_and_unions/errors_of_a_call_smoke.sh` holds each form of call
against functions, fields and operations of the same name.
