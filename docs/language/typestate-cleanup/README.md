# Typestate cleanup: implementation and release gates

This work is shared with Stage0's `codex/wasmbrowser-typestate` branch. Both
worktrees were fast-forwarded from `origin/main` before implementation. This
document distinguishes the target design from capabilities actually verified.

## Target model

`T[State]` has one surface spelling and two distinct sources of authority:

- **Protocol states:** construction and legal, implemented transitions establish
  the state. No field predicate and no synthetic mutable discriminator is needed.
- **Derived states:** pure predicates establish the state from values. A type
  annotation cannot contradict the fields; mutation must re-establish the
  predicate or invalidate the refinement.

Initially these modes must be exclusive for a state family. A transition graph
authorizes a state edge, independently of function names; it is not an implementation of resource acquisition,
release, publication, or any other effect. The legacy generated tag-writing
functions must not become the authority for the new protocol mode.

State identity must include the resolved owning declaration and module. Matching
only a string such as `Open` is not sufficient. Ownership, borrowing, nullability,
and protocol state remain independent facts.

## Delivered foundation

- Contextual constructors cannot contradict their destination's derived state.
  Stage0 already enforced this; Stage1 now has the corresponding check.
- Named derived-state construction, return values, and readonly borrows lower to
  the ordinary struct representation. Backend erasure requires an exact existing
  `(owner, state)` predicate; it does not erase arbitrary unknown brackets.
- `for` exit facts include the zero-iteration path, as `while` exit facts already
  did. A body transition cannot unconditionally establish the exit state.
- Match arms start from the same incoming facts, not the preceding arm's state.
  Their exit facts retain a singleton only when all arm results agree.

These are targeted fixes, not a claim of complete typestate soundness. In
particular Stage1's current flow abstraction is still singleton-or-diverged, not
a general state-set analysis over resolved places and aliases.

## Parts

The rest of this document is split into these parts, in their original order:

- [Implementation sequence](implementation-steps-1-to-3.md): Implementation steps 1–3: explicit state-family metadata, classic construction and consuming transitions, and place-based control flow with exclusive borrows.
- [Implementation sequence: steps 4 to 7](implementation-steps-4-to-7.md): Steps 4–7: derived-state hardening, fallible operations and terminal obligations, retiring positional aggregate-slot syntax, and proofs with WasmBrowser dogfooding.
- [Current regression gates](regression-gates.md): The regression gates that currently protect the delivered typestate behavior.
- [Reachability-aware ownership joins](reachability-aware-ownership-joins.md): How ownership facts are joined only over reachable paths: BindingId-indexed facts, exact occurrence lookup, and observational control flow for loops, transitions and module authority.
- [Protocol values at every boundary](protocol-values-at-every-boundary.md): The user-facing rules, with examples, for using a protocol value only in the state its type names: borrows, `move`, linear values and transitions.
