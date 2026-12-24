# Docs/119 — expression unification forms

This is the stage1-facing specification for the expression forms covered by
`test/parity/control_flow_and_patterns/blocks_and_bindings/docs119_forms_smoke.sh` and the runtime checks in
`test/parity/control_flow_and_patterns/blocks_and_bindings/block_expressions_smoke.sh`. It records the syntax and semantic
boundaries that the self-hosted frontend preserves.

## 1. One expression grammar

An expression may be a literal, call, operator expression, block value, or
value-producing control form. A value form may appear anywhere an expression
is accepted, including an assignment RHS and a return value. Every value form
parses to an `Ast.Expr` and resolves names in its lexical scope.

## 2. Bare block values

An assignment can introduce an indented block without an explicit keyword:

```elisa
value: i64 =
    local: i64 = 40
    local + 2
```

Leading statements execute in block scope; the final expression is the block
value. The tail is evaluated before block-local defers and destructors run.
Locals declared inside the block do not leak out or replace an outer binding
with the same name. Missing values are handled by the normal value-form diagnostics.
A linear value declared inside the block is one of these locals, so it must be used
up before the block ends, on every path through it: moved out as the block's value,
or given to a call that consumes it. A block inside a loop body gets a fresh local
on every iteration, as the loop body does.

The annotation can be omitted when the result can be inferred. `<-` evaluates
the whole block before updating an existing mutable binding:

```elisa
answer =
    half: i64 = 21
    half * 2

remaining: mutable i64 = 100
remaining <-
    consumed: i64 = answer + 8
    remaining - consumed
```

Prefer a block when a value needs intermediate calculations or a local mutable
accumulator. Keep those temporaries inside and expose the final result as an
immutable binding. A simple expression does not need an extra block. Reading
outer bindings is allowed; mutation requires a capture or the state-threading
assignment form below.

The compiler's allocation decisions in `codegen_memory_speed.elisa` use this
style for the permitted iterable, stack budget, and selected buffer name.


## 3. Conditional and loop values

Indented `if`/`else` branches can produce a value. A value-form `if` requires
a final `else` branch. Loop expressions use an accumulator header:

```elisa
total: i64 =
    for item in xs |acc = 0| -> acc:
        acc <- acc + item
```

`break value` in a loop with a simple yielded accumulator assigns `value` to
that accumulator and exits the loop. The loop expression then yields the new
accumulator value. If the loop finishes normally, it yields the accumulator's
current value. The value must have the accumulator's type; a nested loop has its
own break target, so a value-bearing break in a nested statement loop is invalid.

```elisa
found: bool =
    for item in xs |condition=false| -> condition:
        if item == sought:
            break true
```

A value-bearing break takes a postfix guard: `break VALUE if COND` means
`if COND: break VALUE` (docs/125 §6b). This is the spelling to use under
`-Wflow-strict`, which bans the block `if` above. The guard ends the statement,
so a conditional value still needs its `else`: write
`break (a if c else b) if guard`. The loop may also sit on the same line as
its binding or `return`, as a `for` or a `while`:

```elisa
found: bool = for item in xs |condition=false| -> condition:
    break true if item == sought

return while i < xs.count |i: usize = 0, seen: i64 = 0| -> seen:
    break xs[i] if xs[i] > limit
    i <- i + 1
```

A loop used as a value must have a `-> yield` header. A bare `for`/`while`
in value position is an error, because it has no value to produce.

The header may type the accumulator (`|acc: u64 = 0|`) and list captured
outer mutables (`|acc = 0, total|`). A bitwise `|` inside the iterable is an
operator, not a header delimiter; recognition is structural and top-level.

## 4. Capture and mutation rules

`|name|` captures an outer binding for mutation inside a value block. The
binding must exist and be mutable. Mutation of an uncaptured outer binding is
rejected by the value-block checker. Captures are lexical names carried in the
block expression's `captures` side-table.

A wildcard block still requires captures for mutations in its last call.
The call runs once before deferred cleanup, with the block locals in scope.

```elisa
values: mutable darray[i64] = []
_ = |values|
    item: i64 = 3
    values.push(item)
```

### In-place state-threading assignments

A bare `<-` block can update fields of its assignment target and yield that
same target on every branch:

```elisa
structs <-
    structs.cond_bind_depth <- structs.cond_bind_depth - 1
    if structs.cond_bind_depth == 0:
        structs with {cond_bind_names <- [], cond_bind_slots <- [], cond_bind_types <- []}
    else:
        structs
```

This form implicitly captures `structs` for mutation. Its field writes execute
in place; the identity result does not load or store the whole record, even at
`-O0`. Block locals remain scoped and block cleanup runs once on exit. A bare
identifier followed by `with { ... }` inside a value block updates its fields
in source order and yields that identifier.

Recognition requires a direct field update, identity results on all branches,
and no shadowing declaration of the target. Leading statements currently
support simple declarations, assignments, and defers. Other statement shapes
and conditions introducing bindings are conservatively excluded. Other outer bindings still require captures.
Explicitly captured blocks retain their ordinary value-assignment semantics;
this rule does not turn arbitrary record-valued assignments into mutations.
The condition-binding cleanup in `codegen_condition.elisa` and
`codegen_stmt_match_switch.elisa` uses this form.

### Conditional calls that update one binding

When each branch updates the same binding, place the assignment before
the conditional. Each branch can end with a void call that threads the
assignment target through an `lmut` parameter. List any additional mutable
bindings in the capture header.

```elisa
def choose(fast: bool, calls: mutable i64&, state: lmut LargeState) -> void:
    state <- |calls|
        if fast:
            advance(4, calls, state)
        else:
            advance(1, calls, state)
```

Here `advance` updates both `calls` and `state`. When only `state` is
updated, omit `|calls|`. Every branch must thread the same target,
including any `elif` branches. The implicit permission applies to the
final call in each branch. Conditions and earlier statements follow
the usual capture rules.

## 5. `rebind`

`rebind` explicitly threads a value back into existing mutables and can bind a
fresh target with an annotation:

```elisa
rebind total, applied: i64 =
    total + delta, delta
```

Targets are parsed before the RHS, which is an expression or block value. The
frontend preserves target names and resolves the RHS; backend move and
ownership lowering are separate stages.

## 6. Required parity checks

Valid forms must parse cleanly, and name resolution must descend into block
bodies, loop headers, captures, and rebind RHS expressions. The focused smoke
also checks that a bitwise `|` in an iterable is not misread as a header and
that `src/` plus `elisacore_std/` has no parse false positives.

Run both the frontend checks and the compiled runtime checks:

```sh
test/parity/control_flow_and_patterns/blocks_and_bindings/docs119_forms_smoke.sh
test/parity/control_flow_and_patterns/blocks_and_bindings/block_expressions_smoke.sh
```

The implementation is in `src/parser/core/parser_core.elisa`,
`src/parser/statements/parser_stmt.elisa`, `src/parser/statements/parser_stmt_control.elisa`, and
`src/semantic/resolution/control_flow/resolve_value_blocks.elisa`.

## Order of an assignment

`PLACE <- VALUE` evaluates the indices of `PLACE` first, from left to right,
then `VALUE`, and takes the address of the place last. The value may therefore
make the container grow that the place lies in:

```elisa
kept.values[next_index()] <- added(&kept)   # stored in the grown array
```

An index is checked against the length that the container has when the value is
complete. `PLACE += VALUE` is `PLACE <- PLACE + VALUE` with the indices
evaluated once: it reads the old number before `VALUE` runs, so
`total += changed(&total)` adds to what `total` was. The same order holds for
the updates of a container inside another one: in
`rows[0].push(added(&rows))` the row is looked up once the argument is
complete, and the element is appended behind whatever the argument appended.

Stage0 takes the address of an element before the value runs, so such a store
is lost there when the container moves. Write the value to a local first in
code that Stage0 has to compile.

## Collection updates in `with`

`darray += element` appends exactly one element in place. It is a statement,
not an expression returning a reference. Numeric `+=` retains numeric addition.
Use `.extend(elements)` for multiple elements; `+=` never implicitly flattens
an array-valued element or accepts a batch in place of a scalar element.

Field updates support the same operation:

```elisa
structs <-
    if structs.cond_bind_depth > 0:
        structs with {
            cond_bind_names += name,
            cond_bind_slots += slot,
            cond_bind_types += slot_type,
        }
    else:
        structs
```

`with` yields its receiver; `<-` replaces a field, while `+=` updates it.
Fields execute in source order. A complex statement receiver, such as
`rows[next_index()] with {items += value}`, is evaluated once. Appending uses
the collection's existing growth-region and mutability rules, including when
it grows through a reference parameter. Bulk append requires explicit `extend`.

## Copy-update struct literals

`T{..base, field: value, ...}` builds a new `T`: every field written in the
literal takes its new value, and every other declared field is read from
`base`. `T{..base}` is a plain copy. `base` is left unchanged; unlike `with`,
which updates its receiver in place, this is an ordinary value.

```elisa
moved: Point = Point{..origin, x: 10}
inner: Inner = Inner{..outer.inner, tag: 99}
```

Rules: `..base` is the first entry and appears at most once; the usual
trailing-comma rules apply; `T` may be module-qualified or generic wherever an
ordinary struct literal allows it. `base` must be an identifier or a field
path `a.b.c` (bind any other expression to a local first), so it is evaluated
once. It must have type `T`. Field defaults (`x: T = v`) never apply when a
base is present. Unknown and duplicate fields are reported as for any literal.

The form is pure sugar. Stage1's parser expands it while parsing
(`src/parser/expressions/parser_struct_copy_base.elisa`) into the literal a user would
write by hand: the written fields in source order, then `g: base.g` for each
remaining field in declaration order. Semantic analysis, the backend, and
tools that only parse therefore see an ordinary `Expr.Construct`, and
ownership is exactly that of the hand-written literal. The base is kept in
`File.struct_copy_bases` so semantic can check its type
(`src/semantic/type_checks/fields_and_indexing/check_struct_copy_base.elisa`). Covered by
`test/parity/control_flow_and_patterns/blocks_and_bindings/struct_copy_base_smoke.sh`.

## Match arm values

The last expression of an arm of a value-position `match` is the arm's value, as the last
expression of an `if` branch is. A bare `move token` there moves the token into whatever takes
the match's value, after the arm's other statements have run:

```elisa
chosen: Token =
    match choice:
        1:
            raised: Token = bump(move token)
            move raised
        _: move token
```

Each arm moves its value from the state its own statements left: a value one arm used up is
not owed on that arm's path, and a value only some arms move is still owed on the others'.
An arm of a `match` statement gives no value, so a bare `move token` ending one would throw the
token away and is refused.

## Optional scrutinees in value matches

`match opt:` in value position accepts `null`, binder, and `_` arms, each with an
optional guard. `_` covers absence as well as any payload; a binder's guard runs
only on a present payload; a bare `null` arm yields the empty optional. Without
`_`, both a `null` arm and an unguarded binder are required, otherwise
`non-exhaustive match expression over T?; …` is reported (docs/122 §4). The same
shapes lower in statement position, and a value block yielding such a match is
checked through its tail. Verified 2026-09-14 by
`test/parity/control_flow_and_patterns/blocks_and_bindings/block_expressions_smoke.sh` (stage0/stage1 runtime parity at O0/O2,
byte-identical rejection text).
