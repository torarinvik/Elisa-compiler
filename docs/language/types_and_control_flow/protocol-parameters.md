# Protocol parameters and painter receivers

`P` in `def draw[P: Painter](painter: P)` is a type parameter. The caller supplies a painter value; the compiler specializes the function for its concrete type. Calls can infer that type: `draw(my_painter)`.

A protocol annotation in a function's value parameter is shorthand for an inferred constrained type:

```elisa
def draw(painter: Painter) -> void:
    painter.paint()
```

Each such parameter is independent. `def combine(a: Painter, b: Painter)` may receive two different implementing types. Use `def combine[P: Painter](a: P, b: P)` when the parameters must share one type. Reference and mutability qualifiers remain attached to the parameter.

A bare protocol annotation is a compile-time constraint. A field or return type can name a concrete implementation, an explicit type parameter, or a dynamic package.

Use `dyn Painter` when the concrete painter is selected at runtime. `dyn Painter(&painter)` pairs a borrow of the receiver with its method table. Calls through the package use the protocol's declared permissions. The package keeps the identity of the protocol declaration when returned from a module, so two modules can define independent protocols with the same name. Use `dyn Graphics::Painter` to name a protocol by its module path in both an annotation and a constructor. For example, `dyn Graphics::Painter(&painter)` constructs the package and `dyn Graphics::Painter[Canvas]` states its associated type in a signature. Both forms obey module visibility. Packing checks the concrete receiver's declaration, including its module.

A method declared with `self: mutable Self&` requires an exclusive receiver. Pack a mutable binding with `dyn Counter(&counter)` to borrow it exclusively, or transfer a value into `owned dyn Counter` with `dyn Counter(move counter)`. The owned package moves as a unit and drops its receiver when it leaves scope.

Records and tuples can hold owned packages. Move a field to transfer that field
alone. The aggregate drops the remaining owned fields when it leaves scope,
including when a suspended computation is cancelled. A generic record's
ownership follows its instantiated fields, so an unused type parameter creates
no ownership obligation.

A collection such as `darray[dyn Expert]` can hold packages backed by different implementations of the same protocol. An explicit type such as `dyn Expert[Count]` fixes the associated `State` to `Count`. With `dyn Expert`, the compiler tracks the hidden state through the package that produced it.

```elisa
protocol Expert:
    type State
    def start(self: Self&) -> State
    def advance(self: Self&, previous: State) -> State
    def score(self: Self&, state: State) -> i32

def run(expert: dyn Expert) -> i32:
    state = expert.start()
    expert.score(expert.advance(state))
```

Passing that state to a different package is a type error. Use the same stable package binding to open and consume its state.

A generic function can bind the package's associated type in its signature.
`def read_state[T](expert: dyn Expert[T]) -> T` can infer `T` from
`expert.read_state()`. An explicit type argument must agree with the
associated type carried by the package.

A dynamic method can perform an operation declared in its effect row. The caller's handler can resume or cancel the computation. Hidden associated state survives a suspension, and cancellation drops an owned receiver as the suspended computation unwinds. The method table follows the same calling convention when Stage0 and Stage1 compile the provider and caller separately.

Dynamic methods can accept `view[T]` and `mutable view[T]` arguments. Supply a view with the declared element type and writable storage for a mutable view. For a method declared with `view[Item]`, a binding such as `dyn Reader[u8]` makes the parameter `view[u8]`; a generic `dyn Reader[T]` carries the same relationship through specialization. The implementation can read or update through the view during the call, including after resuming an effect, while the storage remains live. The compiler checks the implementation for retention beyond the call and rejects an escaping continuation that holds either view. For example, a method can read an element into a global scalar or wrap the view in a local record. Storing that wrapper in a global would retain the borrow past the call.

A loop that drains a `darray[owned dyn Reader]` gives the current element to
the iteration. If the loop is suspended and cancelled, cleanup drops that
element if it is still owned and drops the unvisited elements. This also
applies to a reversed drain with `rev(move readers)`.

## Functions of another object

A function that takes or returns a package is visible to another object only when it is
exported, like every other function. The other object names it with an `extern`:

```elisa
# pushes.elisa
module Pushes:
    public:
        def all_of(pushes: view[dyn Push], value: i32) -> i32 can[Abort.Panic]:
            for push in pushes |sum: i32 = value| -> sum:
                sum <- push.pushed(sum)

export fn push_all(pushes: view[dyn Push], value: i32) -> i32 = Pushes::all_of
```

```elisa
# another object, which declares the same protocol
extern push_all(pushes: view[dyn Push], value: i32) -> i32
```

Two objects can therefore include the same library file and be linked with each other. Without
the export the linker reports the function that the `extern` names as undefined.

C cannot call such an export ([calling Elisa from C](../../interop/c.md#exports-that-only-elisa-can-call)),
so what holds for C does not hold for it. It may return a `view`, and it may raise errors, which
the export and the `extern` then declare:

```elisa
export fn push_positive(push: dyn Push, value: i32) -> i32 error[Fault] = Pushes::positive
```

The exported signature must name the very package that the target takes. `dyn Store[i64]` and
`dyn Store[u8]` have different tables of methods, as `dyn Push` and `owned dyn Push` have.

## Functions without a receiver

A protocol may declare functions without `self`, for operations that belong to a type. They are
called with a dot after the type, or after a type parameter that the protocol bounds:

```elisa
protocol Sized:
    def count(number: i64) -> i64 error[Refusal]

struct Item:
    held: i64

impl Sized for Item:
    def count(number: i64) -> i64 error[Refusal]:
        raise Refusal.Wrong if number > 9
        number + 10

def counted[Value: Sized](number: i64) -> i64:
    catch Value.count(number):      # Item.count for counted[Item]
        count: count
        Refusal.Wrong: 0

def direct() -> i64 error[Refusal]:
    try Item.count(4)
```

Each instance of a generic function calls the function of its own type. The errors that the
protocol declares are those that `try` passes on and that `catch` has to handle.

`Item::count(4)` is refused, since `::` follows a module. So is a call that two protocols
answer for one type. The type may be a struct, an enum or a number. An implementation for every
`Box[T]`, as in `impl[T] Sized for Box[T]:`, does not yet offer its functions without `self`.

Checked by `test/parity/ownership_and_borrowing/protocols/protocol_functions_smoke.sh`.

For an operation on a value, declare `self: Self` and pass a value. In elisa-ui, `UiPaint::replay(painter)` and `replay_range(painter, start, end)` now use the value receiver. Builtin backends expose `painter()` factories. AppKit and UIKit painter values capture their current graphics context; other backends retain their existing managed backend state.

Runtime regression checks: `bash test/parity/ownership_and_borrowing/protocols/protocol_parameters_smoke.sh`. This executes both compilers' objects and checks rejected protocol uses. elisa-ui also has `test/painter_instance_test.elisa` and its existing Skia recorder suite.
