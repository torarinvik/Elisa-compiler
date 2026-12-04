# Current regression gates

- Stage0: `go test ./src/parser ./src/semantic -count=1` from `compiler/`.
- `test/parity/ownership_and_borrowing/protocols/protocol_graph_stage0_smoke.sh`: Stage0-only graph round trip,
  independent operation names, tag-free layout, and execution at O0/O2.
- `test/parity/ownership_and_borrowing/protocols/protocol_graph_metadata_smoke.sh`: self-hosted Stage1 metadata
  execution and retained semantic rejection; not a transition-acceptance gate.
- `test/parity/ownership_and_borrowing/protocols/protocol_graph_validation_smoke.sh`: paired declaration-level
  graph rejection controls, independent of the unsupported-transition guard.
- `test/parity/ownership_and_borrowing/typestate/typestate_binding_identity_smoke.sh`: lexical binding/type-record
  controls; not a state-transition or full ownership-soundness gate.
- `test/parity/ownership_and_borrowing/typestate/binding_loop_string_shadow_smoke.sh`: paired raw-reference/string
  boundary controls across loop shadowing and restoration.
- Stage1: a fresh seed from this Stage0 worktree, never a stale product bypass.
- `test/parity/ownership_and_borrowing/typestate/typestate_foundation_smoke.sh`: paired semantic positives and
  negatives, complete LLVM emission, and named-state executables at O0/O2.
- `test/parity/ownership_and_borrowing/affine_and_linear/linear_typestate_codegen_smoke.sh`: existing legacy behavior.
- `test/parity/ownership_and_borrowing/typestate/generic_builtin_state_identity_smoke.sh`: distinct builtin state
  identities and rejection of runtime storage of phantom state tokens.
- `test/parity/ownership_and_borrowing/protocols/protocol_state_boundaries_smoke.sh`: protocol states checked at
  every argument, declaration, assignment and return, read-only borrows that keep
  the state, values given away without `move`, linear values that must be used
  up, and transitions after reads, with Stage0's messages on both compilers. A
  value given to a local, an assignment or a return needs `move` wherever it
  names a linear local: directly, in parentheses, in a branch of a conditional
  expression or as a value block's tail, also when the block declares that local
  itself. A `match` or a conditional expression uses a linear value up only when every arm
  or branch it can run does: a `match` that names every variant or ends in `_`,
  but not one over integers with no `_`, which may run no arm at all. An `if`
  whose branches each use the value up and return uses it up too; nothing after
  it runs.

The broader `diagnostics_diff.sh` gate is **not green**: the final 2026-10-03 run
reported 104 missing/changed Stage0 messages. The constructor-mismatch wording
now agrees. Three new legacy-flow negative controls still receive Stage1's
state-focused message rather than Stage0's complete argument-type wording.
Other failures include ownership and lifetime diagnostics. No baseline comparison
has established attribution for the whole corpus; do not label all remaining
failures pre-existing or claim full diagnostic parity from the focused passes.

New features require paired accepted/rejected programs and executable checks
where layout or lowering changes. A timeout or backend decline does not count
as a successful semantic rejection. Deprecation and dogfooding remain gated on
the guarantees above; neither is completed by the current foundation patch.
