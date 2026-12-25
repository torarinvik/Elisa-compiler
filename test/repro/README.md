# Regression programs

Every file here is a small Elisa program that once exposed a compiler bug or pins down one rule of
the language. The scripts in [`test/parity/`](../parity/) and [`test/proofs/`](../proofs/) compile
these programs with Stage1 (and usually with the Stage0 reference compiler too) and check the
result: that a program compiles and returns the expected answer, or that it is rejected with the
expected diagnostic. To find the scripts that use a program, search for its file name:

```sh
git grep -l zeroed_nonnull_reference.elisa test/parity test/proofs
```

## How the folder is organized

Programs are grouped by the part of the language or of the compiler they exercise: an area folder
(for example `error_handling`) holds topic folders (for example `error_handling/try_overloads`), and
each topic folder holds at most 20 files, as [AGENTS.md](../../AGENTS.md) asks. File names say
what a program checks, and they do not change when a program moves, so
`find test/repro -name try_void_else_void.elisa` finds a program by the name an older note gives it.

A few naming conventions help when reading a folder:

- `x.neg.elisa` and `x_rejected.elisa` must be rejected; `x.pos.elisa` is the accepted twin.
- `x_probe.elisa` is a program whose compiled output or answer a script inspects.
- `x_line_zero.elisa` and `x_owner_offset.elisa` repeat names on the same `#line`, to check that the
  compiler tells declarations apart by their position rather than by their name.
- A `.c`, `.ll`, `.wit` or `.elisapgo` file beside a program is the C stub, LLVM stub, WebAssembly
  interface or profile that the program's smoke builds with it.

Most smokes name each program by its full path. A few build paths from a list of names, so they
need all their programs in one folder: for example `test/parity/pymodule_defaults_smoke.sh` reads
`python_modules/default_values`. Two smokes have more programs than one folder may hold and say
where to look instead: `zeroed_reference_safety_smoke.sh` searches below `zeroed_initialization/`
by file name, and `enum_module_alias_smoke.sh` reads `enum_module_aliases/accepted/` and
`enum_module_aliases/rejected/`. Keep a new program for such a smoke in the folder it reads.

### Corpus-wide sweeps

Some smokes run every regression program, not only the ones they name: the `emit_*_parity` smokes
compare each Stage1 output mode with Stage0's, and `opt_pipeline_smoke.sh` checks that every
program's LLVM is valid and that optimization never changes an answer. They get the
list from [`regression_programs.sh`](regression_programs.sh), which returns every `.elisa` file
below this folder except the suites in `borrow_and_escape_suites/`. Its `regression_sweep`
function adds a sweep's own extra programs and keeps the gate's share of them: the gate runs
each sweep as several shards (`# gate-shards: N` in the smoke), and shard K of N checks every
N-th program starting at the K-th.
`test/breadth/malformed_input_fuzz.py` and `test/parity/unsafe_permission_model_probe.py` read the
same set. A new program therefore joins those sweeps automatically.

### Adding a program

Put the program in the topic folder that matches what it checks, and name it after the behaviour
it pins down. When the folder already holds 20 files, split it into two topic folders with clear
names and update the table below. Reference the program from its smoke by its full path.

## Folders

### `ownership_and_borrowing`

Ownership and borrowing outside the regions and arenas area: bindings, references and disjoint borrows.

| Folder | Programs | What the programs check |
|---|---|---|
| `bindings_and_structural_identity` | 14 | Affine bindings, binding qualifiers, and binding identity across functions and scopes. |
| `control_flow_ownership` | 10 | Ownership state tracked through branches, loops and dead paths. |
| `disjoint_borrows` | 12 | Disjoint borrows that must be invalidated by calls, aliases and loops. |
| `references_and_optionals` | 18 | References, optional references and pointers: re-borrowing, null checks, pointer arithmetic and handler capture escapes. |

### `regions_and_arenas`

Regions and arenas: where values are allocated, and the views that must not outlive the storage they point into.

| Folder | Programs | What the programs check |
|---|---|---|
| `arena_reset_leaks` | 19 | Views that must become invalid when an arena is reset through an alias, a helper, a callback or a wrapper. |
| `arena_runtime` | 13 | The arena runtime itself: reuse of reclaimed spans, rewind, tail growth, concurrent region caches and the regions of parallel comprehension results. |
| `arena_use_after_free` | 11 | Closures, JSON handles and views used after their arena is freed, reset or rewound. |
| `destroyed_region_views` | 18 | Views and pool values read after their region is destroyed, in every expression position. |
| `region_blocks_and_growth` | 20 | Region blocks, region parameters and which region a growing container allocates from. |
| `region_owner_identity` | 18 | Region facts attached to the right declaration when names and source lines repeat. |
| `region_pools_and_new` | 15 | Region pools after release and `new[r]` allocation into a region. |

### `string_views`

String views (`sview`) and C strings: their representation, lifetime and runtime behaviour.

| Folder | Programs | What the programs check |
|---|---|---|
| `comparison_and_runtime` | 11 | Comparing, clamping and indexing views, string escapes, and views without the standard library. |
| `get_else_recovery` | 17 | Region-backed views produced by `get ... else` recovery paths. |
| `region_taint_joins` | 14 | Whether a view still depends on a region after branches, loops and matches join. |
| `relocation_and_region_ties` | 13 | Views invalidated when their backing array grows, views tied to call results, unterminated optional casts, scalar casts stored beside views, and names copied out of comprehensions. |
| `representation_safety` | 18 | Constructing views and C strings only from bounded, terminated memory. |

### `zeroed_initialization`

`zeroed` must never produce a value whose type forbids the all-zero bit pattern (non-null references, string views, active enum payloads). `zeroed_reference_safety_smoke.sh` finds its programs anywhere below this folder by file name.

| Folder | Programs | What the programs check |
|---|---|---|
| `cstr_initialization` | 15 | A `zeroed` C string that is or is not assigned on every path before it is read or passed on. |
| `enum_representation` | 9 | Enums whose active variant cannot be zero, and payloads that hold references. |
| `nested_module_aliases` | 11 | Aliases declared in nested modules, chained aliases and aliases chosen by static branches. |
| `nominal_and_generic_identity` | 12 | Structs and generics with the same spelling in different modules: the check must use the declaring type, not its name. |
| `nonnull_references` | 17 | Non-null references and string views built from `zeroed` directly, through fields, arrays, tuples, globals and returns, with nullable and initialized controls. |
| `qualified_aliases` | 11 | Type aliases reached through a module path that hide a non-null reference, handle, view or tuple of them. |
| `relative_and_using_aliases` | 12 | Aliases reached through relative module paths and `using` imports. |
| `value_arguments` | 18 | `zeroed` written directly as a call argument or conditional value, including named, generic, qualified and function-value calls. |
| `value_assignments` | 12 | `zeroed` assigned to a field, an indexed place, a rebindable local or through a reference. |
| `value_literals_and_elements` | 11 | `zeroed` in struct literals, record updates and array elements. |

### `contracts_and_refinements`

Contracts, refinement types, laws and the facts the checker keeps about them.

| Folder | Programs | What the programs check |
|---|---|---|
| `fact_filtering` | 13 | Checks that must still fire after the checker filters or compacts its facts. |
| `field_refinement_scopes` | 13 | Refined struct fields whose facts go stale or are shadowed. |
| `refinements_and_laws` | 13 | Refinement arguments, quantified contracts, laws and frame contracts. |
| `relational_field_refinements` | 3 | Field refinements that name an earlier field, proved at every write from the values the fields will hold. |
| `zeroed_field_refinements` | 15 | Refined struct fields that `zeroed` would violate, through every way a value can be built. |

### `typestate_and_protocols`

Typestates, derived state, and protocol transition graphs.

| Folder | Programs | What the programs check |
|---|---|---|
| `derived_constructors` | 13 | Constructors of derived-state families and qualified typestate applications. |
| `derived_state_sources` | 14 | Where a derived state comes from across branches and loops. |
| `derived_state_updates` | 11 | Record updates and constructors that must keep a derived state consistent. |
| `protocol_graph_transitions` | 12 | Moving a value along a protocol transition graph: authority, ownership and zeroed construction. |
| `protocol_graph_validation` | 9 | Validating protocol graph declarations and the metadata the backend emits for them. |
| `typestate_identity` | 11 | Typestate and protocol checks attached to the right declaration when names and source lines repeat. |

### `error_handling`

Error sets, error unions, `try`, `catch` and `raise`: name resolution of error families and the code generated for them.

| Folder | Programs | What the programs check |
|---|---|---|
| `catch_aliases_and_branches` | 19 | `catch` through aliases, global and nested names, static branches and value-arm prefixes. |
| `catch_qualified_families` | 14 | `catch` over module-qualified and multi-family error sets: exhaustiveness, subsets and the value an error arm binds. |
| `catch_subsets_and_payloads` | 14 | `catch` over subsets and composite payloads, including payloads that cross the C ABI. |
| `error_calls_and_families` | 17 | Calling fallible functions through module paths, default and named arguments, callbacks and generics. |
| `error_set_parameters` | 20 | Error-set parameters and payloads, and the local declarations that shadow imported error sets. |
| `error_union_resolution` | 17 | Resolving error unions and `raise` through overloads, selective imports and static import branches. |
| `error_unions_in_codegen` | 12 | Error unions as the backend lowers them: bare variants, repeated families, alias rebinding and identity by source position. |
| `try_bare_variants` | 18 | `try` on bare error variants and error subsets, and how local types shadow imported error sets. |
| `try_expressions` | 14 | `try` as an expression: typing, field assignment, nested use, void fallbacks and propagation across modules. |
| `try_function_identity` | 9 | `try` must attribute an error family to the right enclosing function when names and source lines repeat. |
| `try_import_visibility` | 18 | Which error family `try` propagates when it is visible through selective, wildcard, sibling or private imports. |
| `try_overloads` | 17 | `try` on overloaded callees whose overloads declare different error sets. |
| `wrapper_return_overload_ranking` | 15 | Wrapper functions that return a callee's errors: overload ranking, defaulted and variadic arguments, and singleton error sets. |
| `wrapper_return_scopes` | 15 | Wrapper returns resolved through nested modules, `using` aliases, wildcard imports and repeated families. |
| `wrapper_return_visibility` | 11 | Wrapper returns of private, sibling and statically selected callees. |

### `enums_and_constants`

Enums, const enums, packed enums and constants.

| Folder | Programs | What the programs check |
|---|---|---|
| `const_enums` | 15 | Const enums and constants: declared values, owner-aware equality and constant folding. |
| `enum_module_aliases` | 30 | Enums reached through module aliases and ancestor modules. `enum_module_alias_smoke.sh` compiles and runs every program in `accepted/` and expects every program in `rejected/` to fail. |
| `enum_module_aliases/accepted` | 16 | Enum constructors and patterns through module aliases and ancestor modules that must compile and return 42. |
| `enum_module_aliases/rejected` | 14 | Enums taken from the wrong declaring module, invalid constant values and mismatched payload patterns. |
| `packed_and_payload_enums` | 20 | Packed enums with their stores, and enums whose variants carry structs, views or other enums. |

### `structs_and_generics`

Structs, sealed hierarchies, tuples and generics.

| Folder | Programs | What the programs check |
|---|---|---|
| `generic_functions_and_fields` | 18 | Generic functions, default arguments, and field access on type parameters. |
| `generic_struct_identity` | 16 | Generic structs keep their declaring module's identity, including recursive layouts. |
| `sealed_hierarchies` | 11 | Sealed hierarchies with common fields, construction, matching and `is` narrowing. |
| `struct_fields_and_tuples` | 9 | Struct field defaults, field reads, and tuples. |

### `functions_and_calls`

Functions as values, overloads and call arguments.

| Folder | Programs | What the programs check |
|---|---|---|
| `lambdas_and_function_values` | 18 | Lambdas, function values and callbacks, including fallible ones. |
| `overloads_and_arguments` | 14 | Overload selection, named and variadic arguments. |

### `modules_and_visibility`

Modules, imports, private sections, static branches, and the authority to read or write globals.

| Folder | Programs | What the programs check |
|---|---|---|
| `global_authority` | 17 | Which functions may read or write a global, and globals shadowed by locals and parameters. |
| `imports_and_aliases` | 17 | Import conflicts, wildcard and selective imports, alias cycles and type path aliases. |
| `module_namespacing` | 19 | Names declared inside modules: constants, enums, structs and aliases with the same spelling elsewhere, and struct constants read from outside their module. |
| `module_struct_fields` | 13 | Struct fields and qualified names across modules. |
| `private_visibility` | 18 | Private declarations: calls to them through aliases, imports and static branches. |
| `static_if_and_blocks` | 15 | `static if` and `static` blocks: which branch is active and which runtime calls they may make. |
| `static_scopes` | 9 | Declarations and diagnostics inside inactive or unknown static branches. |

### `control_flow_and_patterns`

Loops, blocks, conditionals, `defer`, pattern matching and state machines.

| Folder | Programs | What the programs check |
|---|---|---|
| `loops_blocks_and_conditionals` | 12 | Loops, `defer`, block values and conditional expressions. |
| `matching_and_state_machines` | 9 | `match` and `when`, pattern bindings and state machines. |
| `fold_forms` | 6 | Fold comprehensions with two loop variables, several accumulators, an early `while` stop, a wildcard loop variable and a module-level fixed array as the source. |

### `collections`

Dynamic arrays, dictionaries, fixed arrays, JSON documents and queries.

| Folder | Programs | What the programs check |
|---|---|---|
| `dynamic_arrays_and_dictionaries` | 20 | Dynamic arrays and dictionaries: growth, extension, pushes of a whole sequence, global arrays and checked lookup. |
| `fixed_arrays_json_and_queries` | 15 | Fixed arrays, the JSON document API and query expressions. |
| `sequence_protocols` | 8 | The sequence protocols `Iterable[T]` and `Seq[T]`: length spellings, open-ended slices, and loops, folds, comprehensions and queries over every source. |

### `concurrency`

Atomics and threads: memory orders, atomic slots and values shared between threads.

It holds 16 programs directly.

### `foreign_interfaces`

Code that talks to C and C++: extern declarations, exports, generated headers and host linking.

| Folder | Programs | What the programs check |
|---|---|---|
| `exports_headers_and_linking` | 15 | Exported functions, generated C headers, the C translator and native host linking. |
| `extern_functions` | 13 | Extern functions and their parameters, return values and opaque handles. |

### `python_modules`

Elisa modules exported to CPython (`export pymodule`): the generated wrappers, the manifest and the .pyi type stubs.

| Folder | Programs | What the programs check |
|---|---|---|
| `default_values` | 20 | Default parameter values that Python callers may omit, including the out-of-range and malformed defaults that must be rejected. |
| `dictionaries` | 17 | Dictionary parameters and returns, including nested and view-valued dictionaries. |
| `enum_lookup` | 19 | Which enum a Python-facing name or default refers to across imports, private declarations and static branches. |
| `error_payloads` | 20 | Errors that carry payloads (text, lists, dictionaries, structs) raised as Python exceptions. |
| `errors` | 12 | Error families raised to Python, cleanup after a failed conversion, and invalid or reserved error names. |
| `exports_and_names` | 18 | Exported functions, constants and names: duplicates, reserved names, invalid identifiers and wildcard exports. |
| `lists_and_sets` | 16 | List and set parameters and returns, including nested lists and lists of structs. |
| `module_alias_lookup` | 15 | Module and type aliases used in Python-facing signatures and defaults. |
| `object_semantics` | 18 | Python objects, optional and nullable values crossing the module boundary. |
| `structs_and_buffers` | 20 | Structs, fixed arrays, read-only and writable buffers passed to and from Python. |
| `unsupported_shapes` | 20 | Parameter and return shapes a Python module cannot export; each must be rejected with a clear message. |

### `code_generation`

Code generation for each target: aggregates and calls, WebAssembly, GPU and host targets, and shapes found in ported programs.

| Folder | Programs | What the programs check |
|---|---|---|
| `aggregates_and_calls` | 11 | Large aggregates, structure returns and argument counts at call boundaries, and libm calls kept under strict floating point. |
| `gpu_and_host_targets` | 11 | GPU kernels (Metal, PTX), target selection, clocks and profile-guided builds. |
| `narrow_integer_constants` | 1 | Negative constants of types narrower than 64 bits, which LLVM must receive truncated to their width or it optimises them wrongly. |
| `ported_program_shapes` | 11 | Shapes reduced from a ported C program (the `wolf_` files) that once miscompiled: bit flags, pointer globals, matches and optional conditions. |
| `webassembly` | 17 | Programs compiled to WebAssembly and WebAssembly components. |

### `compiler_tooling`

The compiler's own machinery: parser, formatter, documentation output and performance probes.

| Folder | Programs | What the programs check |
|---|---|---|
| `parser_and_source_emitters` | 14 | The parser and the emitters that print source back out (format, documentation, progress, test runner). |
| `semantic_pass_probes` | 12 | Probes for the semantic passes' speed, incremental sessions and internal bookkeeping. |

### `borrow_and_escape_suites`

Accepted and rejected program suites for borrow, aliasing and escape rules ported from Stage0. Each suite belongs to the parity smoke named after it (`append_only/` to `test/parity/append_only_store_smoke.sh`, `grown_param_return/` to `grown_param_return_smoke.sh`, and so on) and is not part of the corpus-wide sweeps.

| Folder | Programs | What the programs check |
|---|---|---|
| `append_only` | 45 | Programs for `@append_only` stores. `EXPECT` lists every rejected program, as a path below this folder, with the text its diagnostic must contain; `EXPECT.stage1` holds rows only Stage1 rejects. |
| `append_only/buffer_field_access` | 14 | Rejected programs that touch an append-only store's buffer fields outside make_room and append, or retire the buffer the wrong way. |
| `append_only/holders_and_threading` | 13 | Structs that hold an append-only store and stores threaded through calls: copies are rejected, explicit moves are accepted. |
| `append_only/store_declaration_and_use` | 18 | How an append-only store may be declared, built, passed and returned, with the canonical accepted store. |
| `grown_param_return` | 33 | Returning a borrow rooted at a parameter that the function grows: programs in `rejected/` must fail in both compilers with the same errors, programs in `accepted/` must compile. |
| `grown_param_return/accepted` | 6 | Returns of a grown parameter that both compilers accept, such as a view of one grown parameter. |
| `grown_param_return/rejected` | 27 | Returns of a grown parameter's borrows that both compilers must reject with the same errors, grouped by shape. |
| `grown_param_return/rejected/conditional_aliases` | 7 | Conditional aliases (`v = p.name if c else ...`) of a grown parameter returned by name. |
| `grown_param_return/rejected/loops_and_rebinding` | 9 | Aliases of a grown parameter that are rebound in loops or through other locals before they are returned. |
| `grown_param_return/rejected/returned_borrows` | 11 | Direct returns of a grown parameter, one of its fields, a slice or an element. |
| `handler_capture_escape` | 29 | A local owner's storage reaching a parameter through a container a call fills: programs in `rejected/` must fail in both compilers, programs in `accepted/` must compile. |
| `lmut_call_aliasing` | 6 | An `lmut` argument named again by another argument of the same call: `rejected/` and `accepted/`. |
| `loop_element_read` | 14 | An element read inside a loop followed by a push that widens the container's element state: `rejected/` and `accepted/`. |
| `param_store_escape` | 30 | A value carrying this frame's storage stored into parameter-owned storage through a local: `rejected/` and `accepted/`. |
| `ref_value_copy_field` | 6 | A reference to a non-scalar value copied into a struct literal field: `rejected/` and `accepted/`. |
| `reference_reborrow` | 28 | `&name` where `name` is already a reference: `rejected/` holds the places where it must be refused, `accepted.elisa` the forms both compilers accept and that must run correctly. |
| `region_array_store` | 23 | An array of a function body's region stored in storage that outlives it, through a reference the body made, a reference parameter or a call that keeps its argument: `rejected/` and `accepted/`, of which `accepted/caller_region.elisa` is also run; `self_containing_struct.elisa` must be reported without a crash. |
| `reference_reborrow/rejected` | 27 | Re-borrowed references that both compilers must reject on the lines each file's `# expect-error-lines:` header names, grouped by context. |
| `reference_reborrow/rejected/bindings_and_storage` | 11 | Re-borrowed references bound to locals, stored in fields or containers, or returned. |
| `reference_reborrow/rejected/call_arguments` | 16 | Re-borrowed references passed as call arguments or used in guards, conditions and try or raise forms. |
