# Protocol values at every boundary

A protocol family such as a command buffer's
`Recording -> Committed -> Completed` is checked the same way by both
compilers. The rules below are what a library can rely on, and
`test/parity/ownership_and_borrowing/protocols/protocol_state_boundaries_smoke.sh` checks each of them on both
compilers with the programs in `test/parity/fixtures/protocol_states`.

### A value is used only in the state its type names

A value's state is the one its type names: a parameter's or a local's
declared type, or the result type of the function a call reaches. Moving a
value into a new local does not change its state; only a transition does.
Wherever a value goes, its state must be the one wanted there:

```elisa
recording: Encoder::Buffer[Recording] = Encoder::begin(commands)
completed: Encoder::Buffer[Completed] = Encoder::wait(move recording)
# argument 1 to "Encoder.wait" expects Encoder.Buffer[Committed], got Encoder.Buffer[Recording]
```

The four places checked, and how each is reported:

| Place | Message |
| --- | --- |
| an argument, owned or borrowed | `argument 1 to "Encoder.wait" expects Encoder.Buffer[Committed], got Encoder.Buffer[Recording]` |
| a declaration's value | `variable "completed" expects Encoder.Buffer[Completed], got Encoder.Buffer[Recording]` |
| a value stored with `<-` | `cannot assign Encoder.Buffer[Recording] to Encoder.Buffer[Completed]` |
| a returned value | `return type expects Encoder.Buffer[Completed], got Encoder.Buffer[Recording]` |

A borrow is spelled with `&` after the type, `mutable` before it when it can
write, and `stack` before that when it borrows a local:
`got stack mutable Encoder.Buffer[Recording]&`. After a wrong value is stored
into a local, later uses of the local are checked against the state it really
holds. In Stage1 the check lives in `src/semantic/ownership/typestate/protocol_states`.

A family declared with the older `typestate` keyword is not checked this
way: its value changes state in place, through its transitions and the
`ensures` postconditions of the functions it is passed to, so its declared
type does not tell the state it holds. Its own flow checks cover it.

### A read-only borrow keeps the state

Lending a value with `&value` to a function that takes `T&` cannot change its
state, so the value keeps it afterwards. This holds when the borrowed
parameter is passed on to another function, and when it is passed again on
every turn of a `for` loop. A writable borrow, `mutable T&`, may still leave
the value in a different state.

### Passing a value without `move`

A value passed to an owned parameter of a protocol state is given away even
when the call does not say `move`, so it cannot be used afterwards:

```elisa
committed: Encoder::Buffer[Committed] = Encoder::commit(recording)
again: Encoder::Buffer[Committed] = Encoder::commit(recording)
# recording was given away by the first call
```

Stage0 allows leaving out `move` only where the called function consumes
the parameter on every path, as `commit` does with its transition, and asks
for `move` otherwise. Stage1 does not ask yet, so write `move` wherever the
called function might keep the value alive.

### A linear value must be used up

A family declared `linear struct` must reach a function that consumes it
before its scope ends, on every path: a local, and a parameter the function
was given by value, alike. Leaving one alive is refused:

```elisa
committed: Encoder::Buffer[Committed] = Encoder::commit(move recording)
0
# linear value "committed" must be consumed before scope exit
```

The type may be written with its module path, `Encoder::Buffer[Committed]`,
or without it inside the family's module. A borrow, `Buffer[Completed]&`,
does not own the value and need not use it up. Both compilers report the
local at its name and the parameter at its function. Being linear belongs
to the declaration a type name refers to, not to the name: a plain struct
that shares its name with a linear one in another module may still be
dropped.

### Statements before a transition

`transition[S](move p)` may follow other statements in its function, as
long as they run straight through and leave `p` whole:

```elisa
def commit(buffer: Buffer[Recording]) -> Buffer[Committed]:
    _ = Objc::call(buffer.encoder, "endEncoding")
    _ = Objc::call(buffer.commands, "commit")
    transition[Committed](move buffer)
```

Each earlier statement is an expression, a local declaration, an assignment
or a contract. It may read a field of `p` or borrow `p` with `&p`, but it may
not use `p` any other way, move it or any part of it, or contain an `if`,
`match`, loop, block or early exit. Stage1 still refuses anything else around
a transition; Stage0 accepts some of it, such as an `if` that leaves `p`
alone.

### A transition may take a local

`p` may be any parameter the function owns, or a local declared with its
state at the top of the function's body. The local's value may be any
expression, such as a new value built from a parameter the function then
gives away:

```elisa
def waited(work: Work[Queued]) -> Work[Arrived]:
    settled: Work[Queued] = Work[Queued]{stream: work.stream, status: drained(work)}
    _ = move work
    transition[Arrived](move settled)
```

From its declaration on, the local follows the rules above. A borrowed
local, `settled: Work[Queued]& = &work`, does not own the value and cannot
be taken. Stage1 also needs the local's type written out; Stage0 accepts a
local whose type comes from its value.
