# Source layout

Where the compiler's source files live, and what each folder is responsible for. Each folder
holds at most 20 files, as [AGENTS.md](../../AGENTS.md) asks; a family of files that include each
other, or that one test reads together, shares a folder. Files keep their names when they move, so
`find src -name check_affine_param.elisa` finds any file by the name older notes give it.

## `src/lexer`

Turns source text into tokens. `lexer.elisa`, `tokens.elisa` and `source_view.elisa` stay at the top because other folders include them.

| Folder | Files | Responsible for |
|---|---|---|
| `scanners` | 10 | Scanners for one kind of lexeme each: comments and #line directives, string and character literals with the bounded character accessor, numeric literals, and the keyword table for identifiers. |
| `unicode` | 5 | Unicode support for the lexer: decoding UTF-8 byte sequences into code points and the generated Unicode letter ranges that decide which characters may appear in identifiers. |

## `src/parser`

Builds syntax trees from tokens. `parser.elisa` is the hub other folders include.

| Folder | Files | Responsible for |
|---|---|---|
| `ast` | 11 | The syntax tree the parser builds (node hierarchy, side tables, source positions, static-if branch tags) and the purely syntactic analyses over it that semantic checks and the backend share, such as value threading and stable-base escape rules. |
| `core` | 10 | The parser's machinery: the Parser struct, token cursor and error recording, block parsing, whole-file token scans, the public parse_file entry, generated-name storage, token-kind spellings, and the static-generate source pre-pass. |
| `declarations` | 14 | Parsing top-level declarations: the declaration dispatcher, decorators and static directives, modules and imports, impl/protocol/effect/permission blocks, handlers, laws, typestates, contract clauses and protocol-typed parameters. |
| `declarations/externs_and_exports` | 10 | Parsing extern and export declarations: extern signatures, their parameters and return shapes, header probes, extern enums, @bounds rewrites, and the export pymodule/type/global forms. |
| `declarations/functions_and_types` | 12 | Parsing function, struct, enum and error declarations: function headers, parameter lists and thread slots, signature clauses, struct member blocks and layouts, enum variants and recursive enums. |
| `effects` | 10 | The parser's handling of effects: effect groups and type references, effect and handler identity, rewriting effect operations against handlers, and compile-time specialization of effect-polymorphic functions. |
| `expressions` | 16 | Parsing expressions: the expression entry point, primary and keyword expressions, array/dict/set literals, f-strings, unary and binary operators with their precedence table, postfix suffixes such as calls and subscripts, lambdas, copy-update struct literals, and decoding numeric literals with their suffixes. |
| `expressions/comprehensions_and_queries` | 10 | Parsing comprehension and query forms: the shared for/if tail of list, dict and set comprehensions, fold comprehensions with their accumulators, early stop and scalar, eight-lane and parallel lowerings, get/try/quantifier expressions, and trailing where-view, projection-query and if-else clauses. |
| `state_machines` | 14 | Parsing `machine over` and `machine from` state machines, checking their laws and coverage, and lowering them to ordinary loops and value blocks. |
| `statements` | 18 | Parsing statements: statement dispatch, assignments, if/while/for/return, block statements, guards, match/catch arms and patterns, when statements, and recovery when a reserved word is used as a name. |

## `src/driver`

The `elisac` command: its options, includes, diagnostics output, linking and the reports it can emit. `elisac.elisa` is the program's entry point.

| Folder | Files | Responsible for |
|---|---|---|
| `ast_summary` | 11 | `-emit ast`: the one-line-per-declaration summary of the syntax tree that the parity tests compare with stage0, plus the token-kind sets it shares with the documentation emitter. |
| `formatter` | 12 | `-emit fmt` and `-emit lowered`: turning the syntax tree back into canonical source text, with separate parts for declarations, statements, expressions, the imports each module or `static if` branch holds, and source-line probes. |
| `frontend_ir` | 11 | Reading and writing stage0's frontend IR bundle (`.elisair`, format v2): the reader with its bounds checks, and the writer for declarations, externs, statements, expressions, patterns and type positions. |
| `frontend_ir/schema` | 13 | The fixed node, field and type IDs of frontend IR v2: the generated type table and the small, proof-checked encoding tables the writer uses for declarations, statements, expressions and patterns. |
| `interface_and_unsafe_reports` | 14 | `-emit iface`, `-emit header`, `-emit c-bind-check`, `-emit c-archive`, `-emit packed` and `-emit unsafe`: a unit's public interface, its C header (also beside an object, `-header`), binding check and archive bundle, the layout of its packed records, and the audit of the unsafe capabilities it uses. |
| `never_leak_lint` | 8 | The -Wnever-leak lint in the driver: its command-line flags and environment values, and the text of each finding (accumulator, push loop, value threading) together with the statistics report. |
| `project` | 15 | The project system and its subcommands: reading project.json and manifests, resolving targets and dependencies, the source include closure, `project view/deps`, `build/run/test/bench`, `init`, and the `project abi-lint` and `easm-lint` checks. |
| `tests_and_reports` | 8 | Smaller -emit modes: running a unit's tests (`test`, `test-runner`, `tests/benches/fixtures`) or its main (`interpret`), and the token list, Markdown documentation and loop-progress reports. |
| `wasm` | 10 | `-emit wasm`: mapping Elisa types to WebAssembly and TypeScript types, scanning the export table, writing the JavaScript/TypeScript facade, and running the host-side build steps. |

## `src/driver/pymodule`

Builds Python extension modules from Elisa code (`-emit pymodule`).

| Folder | Files | Responsible for |
|---|---|---|
| `default_arguments` | 6 | Python-side default argument values: which defaults are allowed, their scalar and container shape policies, resolving enum and alias targets, and emitting the default value builders. |
| `function_wrappers` | 17 | The C wrapper generated for each exported function: argument parsing, the native call, result conversion, cleanup and range checks on every exit path, and turning native error payloads into Python exceptions; and the objects of exported classes, with the borrows a call takes of them. |
| `type_mapping` | 11 | Naming Elisa types for the Python bridge and deciding which may cross it: scalar, container, dict key and value names, finding the function, constant or struct an export names, and expanding the export list. |
| `value_conversion` | 18 | Converting arguments and results between Python objects and native values: dicts, sets, nested lists, borrowed views, optionals, and struct records with their generated C typedefs. |

## `src/semantic`

Name resolution and every semantic check. `semantic.elisa` is the hub, and the entry `manifest.json` names; the files left at the top are reached by scripts and tests through built paths.

| Folder | Files | Responsible for |
|---|---|---|
| `contracts` | 0 | Design-by-contract checks: preconditions, postconditions, refinement types, frame conditions, invariants, termination measures and performance contracts. |
| `contracts/call_and_return_refinements` | 14 | Refinement types on call arguments and function returns, proved with interval reasoning, and refinement facts invalidated before they are used. |
| `contracts/frames_invariants_and_assertions` | 12 | Frame conditions (`changes` and `preserves`), function and loop invariants, and `assert` statements with their proof holes. |
| `contracts/local_and_field_refinements` | 14 | Refinement types and `where` predicates on local variables and struct fields, checked at initialization, assignment and construction, including field predicates that name other fields. |
| `contracts/performance` | 14 | Performance contracts such as `@hot`, `@noalloc`, `@nolock`, `@inbounds` and `NoBoundsChecks`, plus lints for loops that could use `extend` or a reserve. |
| `contracts/postconditions` | 16 | Proving `ensure` postconditions, including the strict-mode prover and the decidable shapes that show a postcondition is violated. |
| `contracts/preconditions` | 16 | Call sites whose arguments cannot satisfy, or provably violate, the callee's `requires` or `where` preconditions. |
| `contracts/termination` | 10 | Termination evidence: `decreases` measures for loops and recursion, mutual recursion cycles, progress safety and infinite loops. |
| `contracts/well_formedness` | 18 | Whether contracts, laws, refinement aliases, `where` predicates and ghost (verification-only) code are written correctly and used only where allowed. |
| `declarations` | 0 | Validation of declarations themselves: annotations and decorators, externs and exports, enum and data-layout declarations, generics and interface implementations. |
| `declarations/annotations` | 15 | Function, struct and enum annotations and decorators, plus removed or deprecated surface syntax. |
| `declarations/data_layouts` | 10 | Data layout declarations: struct-of-arrays and sparse layouts, packed enums and their stores, bit groups and hierarchy stores. |
| `declarations/enums_and_flags` | 15 | Enum declarations and enum values: const-enum storage, refinement parents, flag sets, enum tags used as indexes, and enum values passed where a different enum is expected. |
| `declarations/externs_and_exports` | 16 | Extern (C) declarations and exports: calling conventions, C bindings and layouts, bounds and contracts on externs, and export tables. |
| `declarations/generics_and_interfaces` | 12 | Generic parameters, interface bounds and impl conformance, including variance and associated-type index bounds. |
| `effects` | 0 | Effects and permissions: which effects a function may perform, who may write mutable globals, unsafe operations, and where code may run. |
| `effects/abstract_effects` | 8 | User-declared abstract effects: their declarations, operation signatures, handlers, signals and the laws that constrain them. |
| `effects/execution_contexts` | 11 | Where code may run: values shared across threads and task pools, interrupt-safe and async-entry functions, and host/guest segment transitions with guest-memory overlays. |
| `effects/global_authority` | 8 | Mandatory authority for mutable global storage and the builtin `Global` permission family. |
| `effects/grants_and_permissions` | 14 | Effect grants in `can` blocks and signatures: an effect such as a panic needs a covering grant, function values carry effect rows, and permission declarations must be valid. |
| `effects/unsafe_operations` | 13 | Strict-mode unsafe operations: unsafe calls and views, pointer arithmetic and pointer-erasing casts, fixed index ranges and atomic storage. |
| `error_handling` | 0 | Error unions: declaring error sets, raising, catching and propagating errors with `try`. |
| `error_handling/error_sets_and_catch` | 20 | Error sets and `catch` arms: what a call runs and may raise, which variants exist, whether a catch is exhaustive or names a variant outside the callee's set, and error-set parameters. |
| `error_handling/raise_and_try` | 14 | Raising and propagating errors: `raise` needs an error-union return, error-union results must be handled, `try` targets must be fallible, and removed fallback syntax is reported. |
| `incremental` | 5 | Incremental re-checking: the portable per-function facts, option fingerprints and snapshot encoding that let unchanged function bodies reuse earlier semantic results. |
| `infrastructure` | 7 | Shared plumbing for the semantic passes: the include list of the late checks, the loop-aware view of a file that checkers walk, phase timings, the compiler's build target and target predicates, and small name and type-name helpers. |
| `lints` | 0 | Warnings about code that compiles but is likely a mistake or poor style. |
| `lints/expressions` | 16 | Suspicious expressions: constant or self comparisons, redundant arithmetic or casts, float equality and unused expressions. |
| `lints/flow_shapes` | 7 | The opt-in structured-control-flow lints (`# flow`): flow flags, nesting depth, loop progress, classifier folds and machine tag coverage. |
| `lints/optional_rules` | 1 | Rules of the language whose level the command line sets (`-Wprivate-in-public`, `-Wundeclared-change`, `-Wcontinued-list`). |
| `lints/never_leak` | 9 | The opt-in never-leak lint (`-Wnever-leak`): every local must be used in the last statement of the block that declares it. |
| `lints/statements` | 13 | Suspicious statements: self-assignment, immediate overwrites, discarded results, duplicate literal keys, empty loops, unused imports and growth of by-value container parameters. |
| `ownership` | 0 | Checks that values are owned, moved, borrowed and threaded correctly: affine and linear values, borrows, aliasing, references, value threading and typestate. |
| `ownership/affine` | 13 | Affine and linear values (single-use handles): each must be consumed exactly once, including inside collections, closures and drain loops. |
| `ownership/aliasing` | 10 | Aliasing rules for mutable references: a `mutable T&` or `lmut` argument must not alias another argument of the same call or a borrowed local. |
| `ownership/binding_flow` | 8 | The binding facts recorded during resolution (capabilities, moves, named-state identity) and the ownership flow lattice that tracks whether each binding is live or consumed along every path. |
| `ownership/borrows` | 8 | Borrows that outlive or overlap their owner: a borrow used after its owner moved, interior references used after the owner is consumed, re-borrows of references, and nullable-reference flow. |
| `ownership/continued_lists` | 3 | Lists that two calls went on from: a result that a second call has written over is not read. Each called function is read for whether it puts more behind a list it is given and hands it back. |
| `ownership/references` | 15 | Reference capability rules (a plain `T&` is read-only, and no part of a constant is written): which writes, copies, conditions and arguments a reference binding allows. |
| `ownership/typestate` | 14 | Typestate and protocol states: a value's state must match what a call, field or scope exit expects, and only allowed transitions may change it. |
| `ownership/value_threading` | 9 | Value threading and `lmut` parameters: a threaded value must be passed as a place, handed back by the callee, and not used after it was moved into the call. |
| `regions` | 0 | Memory regions and views: a value or view must never outlive the region or buffer it points into. |
| `regions/automatic_regions` | 11 | Regions the compiler infers for a function body: when a body is wrapped in an automatic region, how its region stacks are ordered, and containers or extracted values that would escape it. |
| `regions/automatic_regions/region_array_stores` | 9 | Arrays of a function body's region stored in storage that outlives it, through a reference the body made, a reference parameter or a call that keeps its argument, and arrays built for storage no region is known for. |
| `regions/call_results` | 8 | What the result of a call may borrow from: each called function is read for the arguments it hands back, and a result that outlives the region of such an argument is refused. |
| `regions/escape` | 14 | Values stored or returned out of the region they live in: nested-region stores, region-tied returns and region-parameter inference failures. |
| `regions/explicit_regions` | 12 | Explicitly declared regions and region annotations on locals: valid annotations and backing strategies, use after `destroy`, owned regions, and linear values placed in regions. |
| `regions/function_summaries` | 10 | Per-function summaries used at call sites: which parameter fields a function may grow, which arguments it stores through a reference, and which parameters its returned view points into. |
| `regions/storage_stability` | 12 | Views that a buffer reallocation would invalidate: growing a container while iterating it or while a view of it is held, and the append-only store discipline. |
| `regions/views` | 13 | Views and borrows of a function's own storage that escape through returns, holders passed in by the caller, captured handlers or containers, and the functions whose locals are built in a parameter's region instead. |
| `resolution` | 0 | Name and type resolution: binding every name to its declaration, walking control flow in source order, inferring expression types, and enforcing module visibility. |
| `resolution/control_flow` | 14 | Ordered, scoped walks over function bodies: when a binding becomes visible, which statements always leave the function, match exhaustiveness, mutability of locals, and the rules for value blocks, value-producing ifs and loops, defer blocks and block lambdas. |
| `resolution/modules_and_visibility` | 16 | Which declarations a module path or import makes visible from a given place: import visibility, private members and fields, duplicate or conflicting imports, and the `::` versus `.` path rules. |
| `resolution/names` | 11 | Resolves identifiers, expressions and type names in function bodies to the declarations they refer to, checking call arity, return paths and struct declaration layouts on the way. |
| `resolution/types` | 19 | Expression type inference and the interned type table: initializer, operator and match-arm typing, generic call return types, and the small policies these rely on. |
| `static_evaluation` | 8 | Compile-time evaluation: `static assert`, `static def` and `static if` rules, and lookups into constant dictionaries. |
| `symbol_table` | 17 | The SymbolTable that every semantic pass reads and writes, the shared vocabulary stored in it (symbols, diagnostic kinds, binding identities, interned names), and the collection pass that fills it from the program's declarations. |
| `type_checks` | 0 | Type compatibility checks that report values which can never fit where they are used. |
| `type_checks/bindings_and_patterns` | 12 | Values bound to a declared type or matched against a pattern: struct and tuple mismatches, or-pattern bindings, string literal bindings and id newtypes. |
| `type_checks/calls` | 19 | Call arguments and callees: argument types (extern parameters included), named and forwarded arguments, overloads, UFCS method calls and calls on values that are not functions. |
| `type_checks/collections` | 17 | Container literals and builtins: element, key and value types, array arity and shapes, set and dict key rules, and `clone` and `copy`. |
| `type_checks/fields_and_indexing` | 11 | Field access, indexing and struct construction on values whose type cannot support them. |
| `type_checks/integer_ranges` | 22 | Integer constants that do not fit their type: literal and cast overflow, impossible comparisons, negative indexes and const-enum value ranges. |
| `type_checks/operators` | 19 | Operator operands of the wrong type, and constant operands that make an operation invalid such as division by zero or out-of-range shifts. |
| `type_checks/slice_stores` | 5 | Stores into a slice, `target[low:high] <- source`: what may be stored, equal lengths, and values that read elements already replaced. |
| `type_checks/void_and_zeroed_values` | 15 | Values that can never be used: a void result in a value position, and a `zeroed` value where zero is not a valid value of the type. |

## `src/backend`

Lowers checked programs to LLVM IR. `codegen.elisa` is the hub; files left at the top are reached by tests and build scripts through built paths.

| Folder | Files | Responsible for |
|---|---|---|
| `calls` | 11 | Emitting calls: direct, named, receiver and indexed calls, constructor-style store calls, call expressions, atomic runtime calls, and store-capturing `submit`. |
| `compile_time_evaluation` | 18 | Work done at compile time: constant folding, constants wider than the folder, conditions on them, constant globals, constant dicts, capacity expressions, the target-dependent `static if` selection, and a late pass that folds comparisons against constant local arrays. |
| `containers` | 11 | Container operations: darray push and growth, dict and set methods, list, dict and set comprehensions, quantifiers over darrays, the loop forms of folds, comprehensions and `count` queries over sources without positions, and the string-view and C-string bridges. |
| `declarations` | 20 | Declaring functions in LLVM: signatures and their ABI facts, extern declarations, the object symbols of functions that go by names of C functions, decorators, parameter attributes with the disjointness proof behind noalias, declaration hoisting, and the value-threading rewrite of owned-in, owned-out functions. |
| `easm` | 9 | The EASM model and its parser: the typed records for EASM, the verified assembly surface that is lowered to LLVM inline assembly, plus the text and operand scanning that builds them. |
| `easm/verification` | 12 | The EASM verifier: per-function, memory-effect and provenance checks, with the small proved policies for registers, address widths, access widths and memory layout that the checks rely on. |
| `enums` | 6 | Payload-carrying enums, sealed enum hierarchies, bitfield groups, and resolving a written variant path to its enum, tag and payload slot. |
| `enums/packed` | 14 | Packed enums and packed stores: registering them, their row layout and identity, reading and writing rows, the packed AST store facts, and the `-emit packed` layout report. |
| `error_handling` | 12 | Error unions and their ABI: registering error families, lowering `try`, `catch` and `raise`, and what a try or catch needs to know about its callee. |
| `expressions` | 9 | Expression emission for literal, string, block, refinement and value-if forms, plus decoding source literals, value conversion and optional values; operators and indexing live in subfolders. |
| `expressions/indexing_and_fields` | 11 | Index reads, slices, casts, struct construction and field reads, and the place addresses and field-access chains they are built on. |
| `expressions/operators` | 7 | Unary and binary operators in expression position, optional comparisons, membership tests, and the scalar arithmetic and comparison lowering behind them. |
| `foreign_interface` | 12 | Everything that crosses into C or Python: generating the C header, the per-target C ABI at an export boundary, export aliases and wrappers, and the Python module bridge with the size, alignment and drop of each exported class. |
| `generics` | 7 | Generic code: inferring type arguments, generic calls, instantiating generic structs and function bodies, static effect lowering, and the mangled symbols monomorphized declarations get. |
| `memory_management` | 14 | Where values live and when memory is freed: regions and hidden arena parameters, automatic region inference, growth arenas, function-local scratch, stack blocks, stable-base arrays, memory speed proofs, global rehoming and deep copies. |
| `module_emission` | 20 | Emitting a whole module: the canonical `module Backend` declaration and its option switches, the emit_module entry points, declaration selection, the expression and statement dispatchers, lambda lifting, DWARF debug info, and the reporting of declines, compiler faults and trace identities. |
| `name_resolution` | 14 | Resolving a name to what it denotes: overload selection, name and annotation lookup indexes, module-qualified owners, and selective imports. |
| `pattern_matching` | 17 | Match statements and match expressions, `is` pattern tests, the facts and tests a match arm needs, and the rewrites that desugar enum shorthand patterns. |
| `statements` | 7 | Statement emission for prefix blocks, expression statements, contracts and their runtime guards; assignments and locals, and control flow, live in subfolders. |
| `statements/assignments_and_locals` | 15 | Assignment statements, stores into a slice, local variable declarations and `return`. |
| `statements/control_flow` | 9 | Branching and loops: `if`/`elif`/`else` and `while` with their null-narrowing proofs, the shapes of `for` loops (user types that joined `Seq[T]` or `Iterable[T]` among them), unrolled range loops, and loop values bound to a local. |
| `target_machine` | 12 | The target machine and what is written from it: target setup, LLVM options, the optimisation pipeline with its late IR rewrites (zero forwarding, remainder reduction, table unrolling, aggregate copies), GPU differences, and parallel object emission. |
| `types` | 13 | Turning type annotations into the backend's value types and LLVM types, plus the sizes, strides and small proved representation policies those types need. |
| `types/registry` | 9 | The tables every emitter threads through a module: the struct and enum registries, struct registration, interned LLVM types, private-field marks, and the declared runtime functions with their Runtime record. |
