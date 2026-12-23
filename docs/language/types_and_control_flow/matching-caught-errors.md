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

The arm stands in a `catch` as above, or in a `match` over the error. An enum hierarchy has the same
arm for each of its categories. A `match` over a caught error names every variant, or its family, or
ends with `_:`; one that leaves an error out is refused and the message names it.

`reason is Reading.Short(length)` tests for a single variant. `reason is Reading` is refused, since a
whole family is told apart with an arm.

`test/parity/error_handling/catch_arms/match_error_families_smoke.sh` runs such matches as a statement
and as a value, and whole families as well.
