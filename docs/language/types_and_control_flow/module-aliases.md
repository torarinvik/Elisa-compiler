# Where a module alias can be used

`using Views as Short` gives the module `Views` a second, shorter name. Code can then write
`Short::Count` for the type `Views::Count`, or `Short::open()` for the function
`Views::open()`.

An alias belongs to the module it is written in, the same way a function or a type does:

- It can be used in that module and in every module inside it.
- It cannot be used beside that module or above it. A use there is refused as
  `unknown type "Short::Count"` (or `undefined identifier "Short.open"` for a value).
- Where several modules on the way out from a use declare an alias of the same name, the
  nearest one is the one used. It hides the others.

```elisa
module Storage:
    module Views:
        type Count = i64

    using Views as Short

    def size() -> Short::Count:
        3

    module Inner:
        # Inner is inside Storage, so Storage's alias is visible here.
        def doubled() -> Short::Count:
            6

# The top of the file is outside Storage: `Short::Count` here is an unknown type.
def total() -> i64:
    Storage::size() + Storage::Inner::doubled()
```

The module an alias names is read from the module the alias is written in, nearest module
first, the same way any module path is. Inside `module Outer`, `using Mixed as M` names
`Outer::Mixed` when Outer declares a module `Mixed`, even if the top of the file declares a
`Mixed` too. Only when no enclosing module declares it does it name the top-level one.

Where one module declares both an alias and a module of the same name, a path that starts
with that name goes through the alias, if the alias is written before the path. Beside
`module P` and `using Parent as P`, both `P::Inner::load()` and `using P::Inner as PI` that
come after the alias mean `Parent::Inner`. A path written before the alias still names the
module: in `using Second as First` followed by `using ForwardBase as Second`, `First` names
the module `Second`.

One module cannot give a single alias two different targets. Declaring
`using Safe as Pick` and `using Wrong as Pick` in the same module is refused with
`conflicting alias: "Pick" already aliases module "Safe", cannot also alias "Wrong"`. This
applies whether the declarations are written directly or inside `static if` branches that
are both taken. Declaring the same alias twice with the same target is allowed. An alias in
a `static if` branch that is not taken is not declared at all.

A qualified type is read the same way. `Views::Count` written inside a module is looked for
inside that module first, then inside each module around it, then at the top of the file.
Where none of them declares it, it is refused as `unknown type "Views::Count"`, and so is a
type reached through an alias when the module the alias names does not declare it.

An import can go through an alias too. Because the alias is a second name for its module,
`using Short` (bring in every public name) and `using Short::Count` (bring in one name)
import from the module the alias names. The alias is looked up the same way as in any other
use: the nearest module on the way out that declares it, and only where it is visible.

```elisa
module Storage:
    module Views:
        public:
            const enum Mode of i64:
                High = 3

    using Views as Short
    using Short::Mode

    # `Mode` comes from Storage::Views, reached through the alias.
    def level(value: i64 = Mode.High.i64()) -> i64:
        value
```
