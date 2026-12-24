# What a module's private section hides

A name declared in a module's `private:` section can be used only inside that module: in the
module itself and in the modules written in it. A module that contains another one does not
reach the inner one's private names, and neither does anybody else.

```elisa
module Vault:
    public:
        def opened(value: i64) -> i64:
            value.doubled()

    private:
        def doubled(value: i64) -> i64:
            value * 2

def main() -> i64:
    Vault::opened(4)      # 8
    # Vault::doubled(4)   "Vault.doubled" is private to module "Vault"
    # 4.i64().doubled()   the same
```

This holds for every kind of name: functions, types, constants, error sets, permissions,
effects and nested modules. It holds for every way of naming one: through the module's path, a
`using`, a method call, a function value, an export, and wherever an expression or a type can
stand, such as a default value, a pattern or a contract. Private struct fields follow the same
rule; see [private_fields.md](private_fields.md).

A private name has no influence outside its module. It hides nothing there, it is no candidate
for a call, and a program may give its own declaration the same name:

```elisa
def doubled(value: i64) -> i64:
    value * 100

def larger() -> i64:
    3.i64().doubled()     # 300: the only `doubled` that can be reached here
```

Stage0 has no method calls of functions that lie in a module and are not imported, so it refuses
`3.i64().doubled()` whether `doubled` is private or not.

An operation belongs to its effect: `Clock.doubled(3)` and `Clock[i64].doubled(3)` perform the
operation of the effect `Clock`, whatever functions are called `doubled`.

## A public declaration shows no private type

What a module offers must be usable with what it offers. A public function may not have a type
that is private to its module in its parameters, its result, its error families, its effects or
the bounds of its type parameters. Neither may a public field, the payload of a public enum's
variant, or a public type alias. The compiler says so where it is asked to:
`-Wprivate-in-public` warns, and `-Werror=private-in-public` refuses:

```elisa
module Shop:
    private:
        struct Price:
            amount: i64

    public:
        def cheapest() -> Price:       # error
            Price{amount: 1}
```

```
public function "cheapest" shows "Price", which is private to module "Shop" (declared at shop.elisa:3:9-14);
make "cheapest" private too, or make "Price" public, for example as a struct with private fields
```

A type inside another one counts as well, as in `darray[Price]`, `Price?`, `Price&` and
`fn(Price) -> i64`. What counts is where a name can be used: a module inside `Shop` that is itself
private may show `Price`, and one that is public may not. A function that a program exports is
public wherever it stands. The methods of a private type, and of an `impl` of a private protocol,
are no fault, because they are reached only through the type.

A type that others may hold but not look into is a public struct with private fields:

```elisa
module Shop:
    public:
        struct Price:
            private:
                amount: i64
```

Stage0 accepts such declarations. Checked by `shown_private_types_smoke.sh` in
`test/parity/modules_and_visibility/public_signatures/`.

## Including a file inside a module

An `include` at the start of a line declares a file's names at the top of the program. One that
is indented in a module declares them in that module, with the visibility of the section it
stands in:

```elisa
module Offered:
    public:
        def answer() -> i64:
            tripled(2)

    private:
        include "./parts.elisa"      # declares `tripled`
```

Here `tripled` is private to `Offered`. A file that such a file includes belongs to the module as
well. The names of a file belong to one module, so a file that is included in two modules, or in
a module and at the top of the program, is refused with both places. An `include` at the start of
a line in such a file may name one that already lies at the top of the program. Stage0 places the names in
the module as well, but keeps the first of two such includes and says nothing about the second.

Checked by `private_names_smoke.sh` and `private_effect_names_smoke.sh` in
`test/parity/modules_and_visibility/private_members/`, and by `included_in_module_smoke.sh` in
`test/parity/modules_and_visibility/names_and_imports/`.
