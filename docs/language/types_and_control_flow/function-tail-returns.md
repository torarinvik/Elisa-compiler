# Function tail returns

Block-bodied functions with an explicit non-void return type return their final
expression. A final `if`/`elif`/`else` or `match` passes that return position into
its branch/arm bodies, recursively. Terminal `catch` arms also inherit return
position; `raise`, `panic`, and `error` retain their terminating statement form. Explicit returns remain valid.

```elisa
def next(x: i64) -> i64:
    x + 1

def absolute(x: i64) -> i64:
    if x < 0:
        -x
    else:
        x
```

A final `static if` passes it into its branches too, `static elif` and `static else` among them.
Only the branch that the target takes counts, so a `static if` without `static else` is no end of
the function on a target that takes none of its branches:

```elisa
def line_end() -> sview:
    static if ELISA_TARGET_OS_WINDOWS:
        "\r\n"
    static else:
        "\n"
```

The bootstrap compiler wants a `return` in each branch there. A bare `static:` block runs at compile
time and gives no value.

Any other block that is a value may end in a `static if` as well: an arm of a `match` or `catch`, a
branch of an `if`, and a block on the right of `=` or `<-`. Its value is the last one of the branch
that the target takes. Where the target takes none, the block has no value and the program is
refused, as it is where such an arm ends in an assignment, a declaration or a loop:

```elisa
page: i64 = match kind:
    1:
        static if ELISA_TARGET_OS_WASM:
            65536
        static else:
            4096
    _: 0
```

This infers the returned value, not the signature's return type. Functions with
no return annotation or `-> void` retain statement semantics. Non-final
expressions, loop bodies, and generic scoped/deferred blocks are not implicit
return positions in this initial implementation. Use explicit return inside
those scoped blocks. A missing branch still fails return coverage; wrong tail
types use the normal return-type diagnostic.

The parser normalizes tails to `Stmt.Return` before type checking, flow analysis,
proof analysis, and code generation. Source positions are retained. No new AST or
backend ABI is needed. A final `match` whose arms each move a linear value therefore
returns from every arm, and the value is used up on every path.

Regression fixtures: `backend/function_tail_error.elisa` checks fallible tails
and catch success/error paths (exit 0). Other fixtures: `backend/function_tail_returns.elisa` (exit 0), and
`diagnostics/function_tail_{type,missing_branch,loop}.neg.elisa` (reject).
The Go stage0 parser implements the same normalization, so the bootstrap compiler
and the self-hosted compiler agree on these tails. Separately built frontend
consumers still need a rebuild from their parser sources. The stage0 regression is
committed in the compiler repository as `26a06695`, with the void/unannotated
correction in `3a5520d`.

## A final `move`

A final `move x` is a tail like any other expression. It gives `x` back at the
end of a function, of each branch of the function's final `if` or `match`, or of
a value block, which hands it to the local the block initializes:

```elisa
def handed_on(buffer: Buffer[Completed]) -> Buffer[Completed]:
    move buffer

held: Buffer[Completed] =
    inner: Buffer[Completed] = handed_on(move outer)
    move inner
```

Anywhere else a bare `move x` statement would throw the value away, so both
compilers refuse it: with statements after it, or at the end of a function that
returns nothing. To give a value a new name, write `move x as y`, which binds it
to the new local `y` for the statements that follow.
In `test/parity/fixtures/protocol_states/`, `accepted/move_tails.elisa` covers
the tails, `accepted/move_as_binding.elisa` covers `move x as y`, and
`rejected/discarded/` the refused statements.

## Tuple tails

A bare comma-separated tuple can be the final expression of a function or of
its terminal branches, just as it can be the result of a value block:

```elisa
def adjacent(n: i64) -> (first: i64, second: i64):
    n, n + 1

def totals(n: i64) -> (sum: i64, count: i64):
    for index in 0..<n |sum: i64 = 0, count: i64 = 0| -> sum, count:
        sum <- sum + index
        count <- count + 1
```

The tuple uses the existing multi-value return representation; it introduces no
heap wrapper. Non-tail bare tuple lines outside value blocks remain rejected.
`test/differential/cases/block_expressions/tuple_function_tail.elisa` covers direct, branch, match,
block and loop results, empty loops, and deferred cleanup. The block-expression
parity gate runs it through both compilers at O0/O2 and compares optimized LLVM
for implicit and explicit tuple returns.

Tuple-valued calls and locals can also be destructured directly or as a block's
result. The backend evaluates the aggregate once, extracts its fields, and binds
or updates the destination variables. This is distinct from `lmut` thread claims;
ordinary struct results retain the existing claim behavior. Tests cover discarded
fields and reassignment, including a counter that detects repeated evaluation.
