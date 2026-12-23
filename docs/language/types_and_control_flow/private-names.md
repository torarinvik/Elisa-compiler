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
a module and at the top of the program, is refused with both places. Stage0 places the names in
the module as well, but keeps the first of two such includes and says nothing about the second.

Checked by `private_names_smoke.sh` and `private_effect_names_smoke.sh` in
`test/parity/modules_and_visibility/private_members/`, and by `included_in_module_smoke.sh` in
`test/parity/modules_and_visibility/names_and_imports/`.
