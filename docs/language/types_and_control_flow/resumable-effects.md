# Resumable effects

Both compilers support immediate replies in static handlers. Write
`resume()` for a void operation or `resume(value)` for a value-returning
operation. Use exactly one such call as the final statement of the handler
method. The compiler checks its positional argument as an ordinary return
value. The caller continues directly without allocating a continuation.

```elisa
effect Ask:
    def get() -> i64

handler static Answer() for Ask:
    def get() -> i64:
        resume(40 + 2)

def main() -> i64:
    can Ask with Answer:
        return Ask.get()
```

Immediate replies alone cannot suspend a computation. A clause that takes
the rest of the computation as its last parameter, of type
`Effects::Resume[Reply, Answer]` from `std:effects.elisa`, suspends it:

```elisa
include "std:effects.elisa"

handler static Twice(offset: i64) for Ask:
    def get(seed: i64, rest: Effects::Resume[i64, i64]) -> i64:
        Effects::resume(move rest, seed + offset) + 1
```

`Effects::resume(rest, reply)` runs the computation from the operation, with
the reply as its result, to its next operation or its end, and returns the
installation's answer. For an operation that returns nothing the clause takes
`Effects::Resume[void, Answer]` and continues with `Effects::proceed(rest)`.
`Effects::cancel(rest)` releases it. `Resume` is
linear, so a clause must use its continuation exactly once. Other clauses of
the same handler may reply immediately. Stage1 implements this subset:

- The installation body is one `return helper(arguments)` statement, outside
  any other installation. The answer type is the helper's return type.
- The helper performs the handler's effect and declares no other abstract
  effect. It may install handlers for others itself, around a call of the
  function that performs both.
- The helper and the functions it calls through the effect are compiled as
  LLVM switched-resume coroutines, at every optimization level. Handlers
  without a `Resume` clause keep their direct calls.
- Suspended helper frames live in a fixed arena inside the installation's
  delimiter; deeper chains spill to the heap. Cancellation runs the deferred
  actions and destructors live at each suspension, innermost first, then
  releases the frames and the installation's region.
- An answer may own region storage, such as a `darray`: it is built in the
  installation's region, which the caller's region adopts.
- A continuation may leave its installation. It is linear, so it does so only
  by moving into the answer, into storage a capture reaches, or into a
  global. Where the answer or a capture type can hold an `Effects::Resume`,
  directly or through a struct, enum or alias, or where a clause may write a
  global, nothing the suspended computation keeps may borrow: a reference or
  view is refused as a handler capture, as an argument of the helper and as an
  operation's parameter or reply, also inside a struct passed by value.
  Elsewhere the installation outlives the continuation and all may borrow.
- Storage an operation sends or receives belongs to whoever keeps it. A reply
  that owns storage, such as a `darray`, is copied into the region the
  computation uses it in, so the clause or the function that resumed may end
  first. An argument that owns storage is copied for the clause where its
  answer, or storage a capture may write to, may keep it; where neither can,
  as for a numeric answer and captures that are values, plain references or
  views, the clause reads it in place. A
  dict, a set or an enum owning storage has no such copy and is refused.
- Where a continuation may leave its installation, the computation copies the
  arguments of its helper that own storage, since the function that built them
  may return first. A handler capture that owns storage is refused there: pass
  the value to the helper, or send it with an operation. So is an argument
  that has a destructor or is linear, since it cannot be copied: build it
  inside the helper.
- A clause may grow storage a capture borrows, such as a `darray` it collects
  into, if every clause of its handler cancels or resumes in tail position.
  A clause that goes on after its resume is continued from inside itself,
  where the region of that storage is unknown, so the growth is refused.
- To share storage with a computation that leaves its installation, pass its
  address as a `uintptr` and cast it back under `trusted Unsafe.PointerCast`.
  The program then vouches for the lifetime.
- A resume in tail position (`return Effects::resume(...)`,
  `return Effects::proceed(...)`, or either as the clause's last statement)
  ends the clause and its storage, then the installation's driver loop runs
  the rest. A generator of any length therefore runs in constant stack. A
  clause keeps nested resumption when its reply borrows, or when it has a
  `defer` block or an `ensure`, since those must see the rest finish.

A handler may take type parameters, each of which must be a whole argument
of the effect it handles. An installation determines them from the effect it
installs, so one declaration serves every instantiation:

```elisa
handler static Feed[Item](take: fn(Item) -> bool) for Yield[Item]:
    def yield(item: Item, rest: Effects::Resume[void, i64]) -> i64:
        if take(item):
            return 1 + Effects::proceed(move rest)
        Effects::cancel(move rest)
        0

def taken() -> i64:
    can Yield[i64] with Feed(fn(value: i64) -> bool => value < 10):
        return naturals(0)
```

Each operation clause becomes a generic function over the handler's
parameters, called with the installation's arguments; a resumable handler's
suspension points are generated once per instantiation. A capture of
function type gives the installation's local that type, so it accepts a
named function or a lambda. A capture declared as a reference takes a
reference: `with Count(&total)` or a reference parameter; a plain local is
refused rather than copied, since the handler's writes would be lost. A
generic helper may perform the effect at its own type parameter, as in
`Arriving[Element].arrived(n)`, and each installation routes it by type to the
handler instantiated for that installation's arguments; a bare effect name in
the helper's module and the installation's qualified one name the same effect.

A bare effect name means the effect of the nearest enclosing module that
declares one, the top level included. The bare name of a private effect is not
found outside its module, where it hides no other effect, enum or struct of
that name; nor does an effect of another module stand before a type that is
nearer.

The functions generated for an installation inside
a module belong to that module, so its handlers, operations and generators may
use the module's private types. Captures, operation arguments, replies and
answers of any size are held by value in the suspended computation's records,
also where the calling convention passes them by pointer.

A clause may ask an effect of a handler further out. Its own row names that
effect, as a function's does. The effect it handles does not, so an effect of a
general library need not know what its handlers perform:

```elisa
effect Known:
    def number(place: usize) -> i32

effect Asked:
    def number(place: usize) -> i32

handler static Remembering(kept: mutable i32&) for Known:
    def number(place: usize) -> i32 can[Asked]:
        kept <- Asked.number(place) if kept == 0 else kept
        kept

def searched() -> i32 can[Known]:
    Known.number(1) + Known.number(1)
```

The place that installs `Remembering` needs a handler of `Asked` around it. A
function leaves that to its caller by naming `Asked` in its row, without a word
of `Known`, which it handles itself:

```elisa
def whole() -> i32 can[Asked]:
    kept: mutable i32 = 0
    can Known with Remembering(&kept):
        searched()

def main() -> i32:
    can Asked with Doubling(3):
        whole() - 6
```

The row names every effect that is left open. That holds for a function that
nothing calls as well: it is accepted with a complete row, and refused where it
performs an effect that neither its row nor a handler in it serves.

A clause runs outside its own installation. So its request goes to the next
handler further out that serves the effect, and never back to itself. That also
holds where the clause asks for the effect that it handles:

```elisa
effect Asked:
    def number(place: usize) -> i32

handler static Counting(count: mutable view[i32]) for Asked:
    def number(place: usize) -> i32 can[Asked]:
        count[0] <- count[0] + 1
        Asked.number(place)

def counted(count: mutable view[i32]) -> i32 can[Asked]:
    can Asked with Counting(count):
        return Asked.number(1) + Asked.number(2)
```

What a clause needs a permission for, such as `Global.Read` or one of the
program's own, concerns the function that installs the handler. That function
names the permission in its row, or grants it at the call. The functions between
the installation and the request name the effect alone. Stage0 asks each of them
for a grant as well.

```elisa
extern getenv(name: cstr) -> cstr can[Global.Read]

effect Serving:
    def serve(left: i64) -> i64

handler static Reading() for Serving:
    def serve(left: i64) -> i64:
        _ = getenv("PATH") can Global.Read
        left

def asked(left: i64) -> i64 can[Serving]:
    Serving.serve(left)

def main() -> i32 can[Global.Read]:
    can Serving with Reading():
        return (asked(1) - 1).i32()
```

A function that serves an effect inside does not have it in its type. So
a pointer to it can be kept in a field, or handed to a function that knows
nothing of the effect.

Each request is a direct call: the compiler makes a copy of a clause, as of a
helper, for the handlers around each place that installs its handler. Therefore
a function may not call itself inside its own installation of a handler that asks
for the same effect again. Each round would add one more handler, and the call is
refused as one without a handler. Outside of that block it may call itself, and
inside too where the handler asks for nothing.

Checked by `test/parity/effects_and_concurrency/effects/handler_outer_effect_smoke.sh`.

A call inside an installation means the function that it means anywhere else, whatever other
modules name alike: that of its own module, then of the file, of the enclosing modules and of the
imported ones. Overloads with different numbers of arguments are told apart. Overloads that differ
only in the types of their parameters are not: where one of them asks for the effect, the call is
refused, and one of the two needs a name of its own.

Checked by `test/parity/effects_and_concurrency/effects/helper_names_smoke.sh`.

An installation names a handler declared in a module by its path, as in
`with Generators::Each(...)`. `std:generators.elisa` provides generators and
two-way coroutines on these handlers:

- `Generate[Item, Final]` is performed by a generator for each item; it
  returns its final value.
- `Each(visit, stopped)` passes items to `visit` while it returns true. It
  answers the final value, or `stopped` after stopping the generator.
- `Collect(&items)` appends every item.
- `Exchange[Out, In, Final]` and `Respond(respond)` answer each
  `exchange(out)` with `respond(out)`.

```elisa
can Generators::Generate[i64, i64] with Generators::Each(fn(value: i64) -> bool => value < 10, -1):
    return naturals(0)
```

`std:scheduling.elisa` runs such parked computations in turns on one thread,
with no runtime behind it:

- A routine performs `Cooperate[Final].pause()` and returns `finished(value)`.
  Installed with `Park()` it answers a linear `Routine[Final]`.
  `round_robin(routines)` runs them until all have finished and returns their
  values in finishing order; `abandon(routines)` cancels them.
- A producer performs `Send[Item].send(item)` under `Offer()`, a consumer
  performs `Receive[Item, Final].receive()` under `Await()`.
  `piped(producer, consumer, capacity)` joins them by a queue of at most
  `capacity` items: the producer waits while the queue is full, `receive`
  answers null once the producer is exhausted, and a consumer that finishes
  early cancels the producer.

```elisa
def countdown(name: i64, turns: i64) -> Scheduling::Routine[i64] can[Scheduling::Cooperate[i64]]:
    for turn in 0..<turns:
        Scheduling::Cooperate[i64].pause()
    Scheduling::finished(name)

def started(name: i64, turns: i64) -> Scheduling::Routine[i64]:
    can Scheduling::Cooperate[i64] with Scheduling::Park():
        return countdown(name, turns)
```

An installation names its effect with concrete types, so `started` cannot be
generic over the routine's value.

`std:parking.elisa` carries a parked computation across a foreign boundary. A
computation may not be suspended through a foreign frame, and a C interface
cannot own a linear value, so the library returns a ticket and keeps the
computation:

- `Parking::park(rest)` answers a `Ticket` of two numbers, or null after
  cancelling `rest` where there is no memory.
- `Parking::claim[Reply, Answer](ticket)` gives the computation back once. A
  spent or stale ticket answers null.
- `Parking::count()` is the number of computations parked.

The ticket does not record its types: `claim` must name those the computation
was parked with. Tickets belong to one thread and to the library that issued
them. Every ticket must be claimed, then resumed or cancelled, before that
library is unloaded.

The following sections specify the complete one-shot suspension extension.

## Operations and answers

An operation accepts an argument A and produces a reply B at its call site.
The protected computation returns R. Its handler maps normal return to an
answer H. The handler's operation clause receives A and an exclusive right
to resume with B and obtain H. These four types can differ. For example,
a generator sends an item, receives a void reply, returns a count and
answers each consumer step with either a suspended item or a final count.

A clause must produce H. It may resume immediately, return an answer carrying
the suspended computation, or finish without resuming. In the last case it
cancels any unconsumed resumption before leaving. A resumed computation can
suspend again and issue a fresh right. Every expression before the operation,
including argument evaluation, runs once. Execution continues with the reply
as the operation result. Errors follow the protected computation's ordinary
error union and propagation rules. A fallible producer exposes terminal
failure separately from a yield or successful completion.

## Scope

Installation delimits the protected expression. Resolve each operation to
the innermost matching instantiated effect, including its type arguments.
That holds as well in a function that names the effect in its own row: a request
in the block of its handler is answered there, and one outside of the block by
the caller's.
Capture the pending work through that installation, including intervening
handlers. Execute the operation clause outside the captured prefix. An
operation performed by the clause therefore reaches the next enclosing
matching handler. An explicit inner installation can handle it locally.
Forwarding performs the outer operation and uses its reply to resume the
inner computation. Unhandled operations must appear in the enclosing effect
requirements.

Resumption reinstalls the captured prefix, including the matching handler,
until the next suspension or completion. The consumer supplies the return
point for that answer. Captured dependencies on outer handlers must remain
live. Resuming under a different lexical grant cannot redirect a captured
operation or widen authority. The clause, its cleanup and the consumer
each require their own permissions. Validate requirements after generic
substitution and through helper calls, including indirect calls.

## Ownership and exit

- Suspension transfers the active frame chain to exactly one owner. Resume
  and cancel consume that owner before calling any user code. Re-entry,
  copying, double use and use after move are invalid. Safe handles are local
  to one thread. An external caller must serialize access and validate owner,
  generation and state before dispatch. Never recycle a live identity.
- A continuation stored in a tuple, a struct field, an enum payload or an
  optional stays the one owner's to use up. Each part is tracked on its own:
  reading `held[1]` does not answer for a continuation in `held[0]`. An
  optional owes its continuation until it is moved, taken out with
  `if waiting is found:` or known to be null on that path, so it cannot be
  overwritten or dropped while it may hold one. See
  [a continuation in a tuple](../../../test/fixtures/effects/resumable/resumable_kept_in_tuple.elisa)
  and [in an optional](../../../test/fixtures/effects/resumable/resumable_kept_in_optional.elisa).
- All captured borrows and arenas must outlive the last possible use,
  including cleanup. Preserve exclusive access across suspension. A loan
  into producer storage prevents resume, cancellation and destruction for
  its duration. Reject a loan that can escape those bounds. Pin frames with
  interior references unless relocation is proven safe.
- Suspension runs no deferred actions. On return, error, early termination,
  cancellation or destruction, unwind only the exiting frames, innermost
  first. Run registered actions in reverse registration order, exactly once.
  Drop only initialized, still owned values. Consumer failure or loop exit
  drops the producer unless ownership was transferred. Reject cleanup that
  may suspend or let an error escape. Fallible cleanup must handle errors
  locally. Process termination lies outside the cleanup guarantee.
- A helper that can fail makes its installation fail with the same error set:
  `return try helper(arguments)` inside a function declaring that set. A
  raise finishes the computation; the installation releases its frames and
  raises the error, with its payload, to its caller. Because a continuation
  continued inside a clause could not pass the error on, such an
  installation's clauses continue only by `return Effects::resume(...)` or
  `return Effects::proceed(...)` in tail position, where the installation's
  driver continues the computation. Any other continuation is refused at
  compile time; a clause may still cancel or answer.
- Reserve space before moving ownership into a frame. If reservation fails,
  propagate a declared resource error and unwind the still-owned state.
  Bounded storage must expose its capacity and alignment. A direct handler
  requires no resumption storage.
- Propagate possible suspension across the entire call chain. A foreign
  call must return before suspension crosses its boundary. Use an explicit
  typed step protocol for independently compiled participants. Keep their
  code loaded until every outstanding frame has been destroyed.

## Reference traces

With handlers installed from outermost to innermost as A1, A2, B, performing
A captures B and A2. A performed by the A2 clause reaches A1. Resuming
restores B and A2. Cancelling the original suspension instead cleans up B
then A2, leaving A1 active. After resume, even a second suspension at the
same source location cannot make the original handle valid again.

The [Lean model](../../../test/semantics/Resumption.lean) verifies stack
restoration, stale ticket exclusion and cleanup accounting for one sequential
machine. Its effect numbers stand for resolved identities. It assumes valid
borrows, distinct registrations and terminating cleanup. It does not prove
type checking, code generation, cleanup implementations or the foreign ABI.

Run `bash test/semantics/check_resumption.sh` with Lean 4, both compilers
and the Stage1 runtime built. The oracle generates cases for nested and
shadowed handlers, missing operations, cancellation and stale replies.
It compares the [Elisa control header](../../../elisacore_std/resumption.elisa)
with the model at each optimization level. The header records a delimiter
depth and generation. It is copyable metadata, so it cannot serve as an
owned continuation. The check covers the unwind boundary for one action
per frame. Executing deferred actions requires a separate frame owner.

Run `bash test/semantics/check_resumable_effects.sh` with Lean 4 and Stage1
built to hold the compiler's resumable handlers to the same model. The model's
`cancel` gives the cleanup order of a computation cancelled at each of its
suspension points, up to five frames deep, and the compiled
[checks](../../../test/semantics/resumable_effect_checks.elisa) must run the
destructors of the abandoned frames in exactly that order at -O0 and -O2.

The [explicit suspension example](../../../test/semantics/suspension.elisa)
uses a linear owner with private fields. It stores a plain frame by value,
a typed reply function and a cancellation function. Each exit consumes the
owner before calling user code. The consumer lends mutable context for
that call only. The test checks two live owners, cleanup on both exits
and rejection of a reply after cancellation.

This interface requires explicit consumption. It does not insert cleanup
when code deliberately discards a value with `_ = move`, infer captures,
or transfer a suspended stack between threads. The example covers plain
copyable frame fields and callbacks with no ambient effects. Resource-owning
captures need separate destruction and lifetime checks.

### Explicit suspension

The [single-point example](../../../test/semantics/generated_suspension.elisa)
returns a suspension as the result of an ordinary handled operation.
In an `@resumable` producer returning `Suspension[Frame, Reply, Answer, Context]`,
place a `defer block` immediately before `reply: Reply = suspend(saved)`.
The code before the binding runs once. Each compiler splits the tail and cleanup
into separate functions. The reply path registers cleanup before running
the tail. Cancellation invokes cleanup directly. Both receive the named
frame by value and use the final parameter as the context lent at exit.
Keep all live local data in the named frame.

Each producer currently has one top-level suspension point. A caller
can propagate the owner unchanged or attach its own continuation.
For portability, spell the reply and context types as matching simple
or qualified names. Stage1 checks these names before generating callbacks.
The final parameter must have type `mutable Context&`.

### Nested calls with a known depth

The [three-frame example](../../../test/semantics/nested_suspension.elisa)
uses a Boolean reply at the leaf and integer answers between callers.

```elisa
saved: i64 = value + 1
defer block:
    trace.events <- trace.events * 10 + 5
answer: i64 = suspend(saved, leaf(value, trace))
answer + saved
```

Both compilers evaluate the child once and combine its suspension with the
caller's tail using `Resumption::chain`. The combined owner accepts the
child's reply. The child completes and cleans up before its answer enters
the caller. Cancellation runs the same cleanups inside out, skipping the
tails. Each callback borrows the context supplied at consumption.

The frame type is `Chain[Inner, Outer, Reply, Value, Answer, Context]`.
`Inner` is the child's frame, `Outer` is the caller's saved value and
`Value` is the child's answer. A chain stores both frames and their
callbacks by value. Its size grows with the statically declared depth.
This representation requires explicit frames and cannot express recursion
of runtime-dependent depth.

### Scoped replies

Use `Resumption::respond(move pending, consumer, &context)` when the
consumer can decide synchronously. It reads the request from the context
and returns an optional reply through an error union. A present reply
(including `false`) resumes the producer and returns its answer. Returning
`null` cancels and yields `null`. Raising cancels before propagating the
consumer's error. The consumer never receives the suspension itself.

For delayed decisions, transfer the owner or explicitly call `resume` or
`cancel`. Both compilers reject an unconsumed local at scope exit. They
also reject `_ = move pending` outside the owning module. Discarding a
linear value with private fields requires access to its representation.
Discarding a borrow leaves the owner and its cleanup obligation intact.
The scoped guarantee applies once `respond` owns the value.

### Bounded recursive descent

Use `Resumption::descend` for a runtime number of levels with one frame
type and a common reply and answer type. The [executable example](../../../test/semantics/recursive_suspension.elisa)
supplies a mutable view of vacant `Slot[Frame, Value, Context]` records.

1. Before each level, check for a free slot. Call `enter(input, context)`
   once and transfer its suspension into that slot.
2. `child(saved)` gives the next input or `null` at the leaf. Only the leaf
   invokes the consumer. It returns a reply or `null` to cancel.
3. Remove each slot before calling its tail or cleanup, from leaf to root.
   On exhaustion, skip the consumer, cancel the initialized prefix and
   raise `FrameError.Exhausted`. No slot is reserved for a rejected level.

The caller lends the buffer exclusively until the call returns. Use plain
copyable frames. The scope cannot escape and the callbacks cannot raise.
This interface uses an explicit child function. It does not yet transform
ordinary recursive calls or allow a tail to suspend again.

For the example's 64-bit layout, each slot occupies 32 bytes, aligned to
8 bytes. The 64-slot control uses 2 KiB. The regression script checks
optimized IR for direct allocator calls. The 4,096-slot stress case uses
128 KiB. On arm64 macOS, Stage0 places that large local on the heap and
Stage1 on the stack. Descent itself uses the supplied storage throughout.

### Scoped bidirectional exchange

[The exchange example](../../../test/semantics/exchange.elisa) uses
`Resumption::exchange(initial, produce, pause, consume, close, context)`.
The producer receives the current state. Returning `null` completes the
exchange with that state as its final value. For each item, `pause` creates
one suspension and `consume` sees the item. Its reply determines the next
state. Production waits for that reply, so even an unbounded producer has
at most one outstanding item.

A consumer returning `null` cancels the pending suspension and the exchange
returns `null`. Producer and consumer errors share an error family. A
consumer error unwinds the suspension before propagating. On completion,
stop or error, `close` runs once after any pending cleanup.

Use copyable items and explicit state. This driver calls the consumer
synchronously and creates a fresh one-shot suspension per item. It does
not expose a detachable iterator or capture an arbitrary producer loop.

### Parking a suspension across calls

Use a linear `ResumptionCell` when a local consumer needs to return control
to its caller before choosing a reply. Start with `vacant`. Each successful
`park` consumes a suspension and returns a generation ticket. If the cell
is occupied or its 64-bit generation counter is exhausted, `park` cancels
the incoming suspension and returns `null`. The previous occupant survives.

Keep each ticket with its original cell and context. Two cells can issue
the same number. The ticket alone grants no exclusive ownership. With a
matching live ticket, `deliver` clears the slot before invoking the reply
callback and `withdraw` clears it before cleanup. A stale or repeated claim
returns `null` or `false`, respectively. Consume the cell with `dispose`
before leaving scope to cancel any remaining suspension.

The [scoped producer example](../../../test/semantics/parked_suspension.elisa)
keeps the item and ticket in a copyable cursor. Advancing replies to the
current offer. A short-circuiting query closes the cursor and cancels the
last offer without requesting another. The adapter explicitly starts each
offer and dispatches through stored callbacks. It requires serialized local
access and supplies the mutable context at each call. It provides neither
automatic capture of a producer loop nor cross-thread synchronization.

### Scheduling local replies from worker readiness

The [cooperative race](../../../test/semantics/cooperative_race.elisa)
parks two computations on the calling thread. Workers receive integer keys
and return integer replies. The scheduler polls both joinable handles with
[`poll_ready`](../../compiler/thread-readiness.md), yielding while neither
is ready. If both report completion in one round, the first wins.

The scheduler joins the winner, cancels the losing continuation and delivers
the winning reply. Cancellation only unwinds the local computation. The
other worker still runs to completion and must be joined before leaving the
scope. This bounds each race to two handles and two suspensions. Polling
with a yield can still consume CPU while waiting.
