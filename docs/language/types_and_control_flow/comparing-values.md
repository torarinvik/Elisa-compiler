# Comparing structs and enums with `==`

`==` and `!=` compare what two values hold. Where a type has no such comparison, they are refused.

**Structs** are compared by the method `__eq__`, which a struct has once it joins `Eq`. Without one
the comparison is an error.

**Enums** are equal where both are the same variant and each field equals the other's by its own
`==`. Texts are compared by content, and floats as floats, so a NaN is unequal to itself:

```elisa
enum Value:
    None
    Text(text: sview)
    Pair(left: i64, right: sview)

def is_empty_text(value: Value) -> bool:
    value == Value.Text("")
```

An enum with a field that has no `==`, such as a `darray` or a struct without `__eq__`, has none
either. The message names the variant.

**Recursive enums** have no `==`. The compiler stores their values as handles, and to compare what
they hold is to walk both trees. Compare them with `match`, field by field.

An enum declared `packed`, or in a family with `layout(handle: ...)`, says itself that a value is a
handle. There `==` asks whether both are the same node, not whether two nodes hold the same.

An enum with an `impl Eq` of its own is compared by its `__eq__`, whichever of these it is.

Enums with fields cannot be keys of a `dict` or elements of a `set`, nor stand before `in`.

**Lists, fixed arrays and views** have no `==`. The standard library's `equal_elements` compares two
of them, given as views. They are equal when they are as long as each other and each element equals
the other's by its own `==`:

```elisa
include "std:collections.elisa"

def same_start(first: darray[i64], second: i64[4]) -> bool:
    equal_elements(first[0:2], second[0:2])
```

Bytes are compared as memory, and take no longer than two texts do.
