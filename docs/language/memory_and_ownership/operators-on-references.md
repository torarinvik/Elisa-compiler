# Operators on references

An arithmetic or bitwise operator reads through a reference to a number and computes on the
value it refers to. This holds for a reference on either side and for two references:

```elisa
def difference(left: u8&, right: u8&) -> i32:
    (left - right).i32()
```

With `left` referring to 105 and `right` to 104 this is 1. The result has the type of the
value, not of the reference. `<`, `<=`, `>` and `>=` read through in the same way, so
`left < right` orders the two values, and so does any comparison between a reference and a
value. A narrowed optional reference and a reference held in a field behave like any other
reference.

`==` and `!=` between two references are different: they ask whether both refer to the same
place. Compare the values by copying one of them out first (`value: u8 = left`).

A struct with operators of its own, such as `BigInt`, is read through a reference too:
`left + right` is the sum of the values that two `BigInt&` refer to. Where such an operand is a
number, `&count` stands for the number as well. A struct is never given by its address where
the struct itself is wanted: `take(&pair)` for a parameter `pair: Pair` is refused.

## Moving a byte pointer

One form computes an address instead. `+` or `-` between a byte pointer (`u8&` or `void&`)
and an integer offset gives the pointer moved by that many bytes, and `offset + pointer` does
the same:

```elisa
def next_byte(base: u8&) -> i32:
    can Unsafe.PointerArithmetic:
        return (base + 1).i32()
```

A `# strict` file must grant `Unsafe.PointerArithmetic` around it. The other operand has to
be an integer: two byte references never form an address computation, so `left - right`
above needs no grant.

A `mutable u8&` takes a byte and no address, so `count <- count + 1` is refused, and so is
`count, wide <- count + 1, 3`. `count[0] + 1` is the byte plus one.
