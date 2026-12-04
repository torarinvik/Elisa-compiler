# Historical local implementation snapshot (2026-10-11)

Historical VAST timings are motivation, not the current local baseline;
qualification uses local compute and pinned compiler/runtime tuples.
At that date, the `main` worktree had an opt-in persistent-cache implementation
for one narrow Global-authority case. A fresh self-host build and focused parity
controls passed then, but this was not the general semantic cache described
below and had no performance qualification. The current status is recorded in
the implementation stages below.

Current-invocation authority event reuse has passed native diagnostic and ordered
effect-array parity tests in isolated candidates. It reuses observations during
one compilation, without loading records from a previous build. A matched profile
of the earlier candidate did not establish a robust end-to-end speedup. The field
index and immutable field views in candidate `400d4173` passed a frozen native
gate, but its own compiler product and performance remain unqualified.

The backend source separately prepares stable logical shards, restricted LLVM
bitcode snapshots with verifier checks, and an exact target-machine recipe. These
drafts still need native qualification. They are boundaries
for object reuse; they do not skip semantic analysis or IR construction. The native
streaming digest is still a source draft. Persistent cache admission, atomic object
publication, and scheduling only cache misses remain to be implemented and tested.
Producer and loaded LLVM identities must be verified against actual artifacts;
environment paths or supplied digest strings alone cannot authorize a hit.

The function-fact collector and snapshot codec are connected to an explicit
`ELISA_STAGE1_INCREMENTAL_CACHE_DIR` opt-in. The driver reloads a bounded,
versioned snapshot and recollects facts from the exact current AST/source/token
tuple. Persisted flags and facts remain hints for matching only; they never
authorize a checker skip. Current-source records with unique top-level definition
anchors, successful supported-body scans, and zero direct facts can skip the
Global-authority inference walk and, when enabled, its report walk, repeated
effect-source body scans, and the two per-body panic-coverage walks, including on
cold runs. A direct-call-only body can also replace the Global-authority inference
walk after its targets are resolved against the current function index; its report
walk stays cold. When Global permission enforcement is enabled, Read/Write axes
project freshly collected facts for eligible flat bodies without local bindings,
while retaining each function slot; verified zero-fact bodies contribute empty
axes. The live collector now leaves every plain `Stmt.Assign(..., Assign, ...)`
out of the incremental fact lane, regardless of target or RHS; literal
`Stmt.VarDecl` bindings remain independently eligible. This conservative cache
boundary avoids relying on incomplete name indexes while the Global-permission
and Global-authority walkers disagree about fresh identifier targets. It
preserves cold/warm parity without deciding assignment semantics. The current
source has now been compiled into a provenance-checked O0 Stage1 product. On
2026-10-28, `test/parity/incremental_compilation/control_scripts/incremental_ga_cache_control.sh` passed with
`ELISACORE_RETAINED_SERVER` explicitly empty. It compares diagnostics and exit
status across cold, first-cache, warm, body-edited, strict/permissive, forged,
and corrupt-sidecar runs, and checks the current-source Global-authority,
effect-source, panic-coverage, and Global-permission skip counters.

The panic pass still builds its wrapper index and annotation views and visits
declarations; only bound-name collection and its body walkers are skipped. The
conservative collector rejects local reference writes, nested grant blocks,
parenthesized expressions, and
unsupported syntax so these skips preserve authority behavior and walker-depth
diagnostics. Global-authority replay also stays cold for the whole unit when
inline-grant annotations are present, because their spans are not yet bound to
function facts. Other bodies, checkers, closure construction, and report publication
stay on the cold path. Invocation-local body anchors are rebuilt on each parse.
For the disk-sidecar path, semantic diagnostics are recomputed every invocation;
that path does not replay semantic results or qualify an incremental-compilation
speedup.

The opaque `IncrementalSemanticSession` handle also supports edits within the
same canonical include graph, options, phase, and semantic version. Semantic
owns its retained state. The session compares an
exact declaration surface that retains function headers, then copies facts only for
functions whose tokenized bodies are unchanged; copied owners and byte spans are
rebuilt in the new snapshot, and current parse anchors are regenerated. Changed or
unsupported bodies take the collector walk. Disk sidecars never authorize this
cross-edit fact reuse. Ordinary one-shot CLI compilation still uses the
session-disabled wrapper. The opt-in `semantic-session` host retains one session
across requests; the opt-in `compile-session` host retains a source-bound session
for up to 32 requests per epoch. Both call the session-aware entry point. The new
`test/parity/incremental_compilation/control_scripts/incremental_semantic_session_control.sh` control drives cold, exact,
edited, invalid, and restored requests through the normal Stage1 wrapper. It checks
the status protocol and the reported session hit/edit decisions; it still needs to
run against a fresh Stage1 product before qualifying the host's runtime behavior.

The long-lived session also retains bounded self-assignment linter facts per
function. When the function key and body tokens match exactly, it rebinds saved
target and statement token ordinals to the current source, then replays those
diagnostics. Bodies without complete, valid anchors use the original streaming
checker. These linter facts are process-local and omitted from disk sidecars.
`self_assignment_bodies_scanned` and `self_assignment_bodies_reused` report this
path separately from direct-fact matching. The session control also checks that
warning locations move with an inserted source line, that a captured-loop
self-assignment stays on the checker fallback and is still reported, and that the
report records replay for supported straight-line bodies. It is a correctness control,
not a performance measurement, so it does not establish a compiler speedup.

The existing narrow parity controls previously covered cold, first-cache, warm,
body-edited, option-changed, structurally valid forged-sidecar, and corrupted-cache
runs for diagnostics and exit status, plus canonical effect rows in direct checker
controls. They predate the current-source skip expansion and tightened fact
eligibility; those changes still need parity and performance qualification. They
do not validate reuse of semantic body analysis. Existing
Global-permission, static-generation, and source-identity shadow gates also pass.
Further invalidation workloads must cover dependencies before eligibility expands.
No timing claim is made from these parity controls. Small cross-language
frontend/object timings do not prove incremental performance or professional
compiler efficiency across representative projects.

Prior-snapshot function-key lookup is indexed on `main` (integrated at
`93cc402c`). Seven paired shared-Mac warm-cache runs showed a median paired
speedup of about 5.0x by the runner's `wall_seconds` metric for the dense
4,096-helper case, with identical prior snapshot bytes, diagnostics and reuse
counts. This is outer wall time and includes `/usr/bin/time -l` wrapper startup
and capture overhead. Small and low-query cases were near parity by the same
metric. The runner separately records and reports `compiler_real_seconds`; that
metric does not underlie these headline ratios unless its specific paired ratio
is quoted. These are exploratory opt-in warm-cache results, not qualified Linux
results or evidence of default cold-compilation speed.

Current-function name uniqueness now also uses an index. Its exact-name hash buckets retain byte
comparison and reject a name immediately after the second exact match. In seven
shared-Mac pairs, a 4,097-function collector workload with mostly unsupported
generic bodies had a 3.046x median paired speedup by runner `wall_seconds`, the
outer wall metric that includes `/usr/bin/time -l` wrapper startup and capture
overhead; full canonical encoded snapshot bytes matched in every pair. The
runner separately records and reports `compiler_real_seconds`; that metric does
not underlie this headline ratio unless its specific paired ratio is quoted.
This span excludes parsing, object emission and linking. The full self-host
compiler seed and incremental correctness gate passed, including uniqueness and
prior-key controls at O0/O2, exact legacy encoding,
warm/cold diagnostic and effect-row parity, source revalidation of forged
sidecars, body/option invalidation, generated input and corruption misses.
These correctness checks support integration; the timing result remains scoped
to this collector workload rather than general compiler speed.

Cache preparation also needs its own cost accounting. The current snapshot helper
verifies the parent, builds owners, clones the complete module, strips foreign
bodies, verifies the clone, and serializes bitcode for each shard. A production
cache path should prepare the immutable owner inventory and parent verification
once, then reuse each restricted shard for hashing and any miss emission. Record
clone, restriction, verification, serialization, hashing, lookup, and emission
costs separately. Measure hit count and total elapsed time on a compiler body edit;
valid keys alone do not prove that caching improves throughput.

Per-variant arena storage remains a separate language/runtime requirement. The
current packed AST uses an AoS store with side words; that is not evidence that
each AST variant has its own iterable array. A future arena ADT layout must retain
pattern matching and stable handles, expose bounded variant iteration, preserve
ownership and reference invalidation rules, and support bulk construction before
parallel traversal. Benchmark allocation and traversal costs independently of
incremental reuse, including scalar and vectorized loops over eligible fields.
