# Proof admission checks

This folder holds the compiler's proof admission checks. Each check is a Python script named
`check_<topic>.py`. Most checks come with two Elisa proof models beside them:

- `<topic>.elisa` states properties the compiler relies on, for example that an index guard keeps
  every access in bounds. The prover must prove it.
- `<topic>_rejected.elisa` states deliberately false variants of those properties. The prover must
  refuse it, which shows that it would notice if a property stopped holding.

A check first reads the compiler source that the models describe (under `src/`, `elisacore_std/`
or `test/`) and stops when that source no longer has the shape the models assume. It then runs the
strict Elisa-proof executable on the models, confirms with `shared_helpers/proof_product_gate.py`
that the executable was built from this compiler checkout, and compares the reports with what it
expects: everything proved in the first model, exactly the false claims refused in the second.
About a hundred checks, most of them named `..._owner_identity`, have no models and only read the
compiler source.

## Running the checks

Proof runs need the sibling `elisa-proof` repository, checked out next to this one as
`../elisa-proof` and built so that `build/elisa-proof` and its build manifest match this compiler.
Most checks also read `ELISA_PROOF_ROOT` and `ELISA_PROOF_BIN`, which select another checkout or
executable.

```sh
test/proofs/run_all.sh                     # every check under test/proofs, in path order
python3 test/proofs/lexer/line_map/check_lexer_line_map_path_cache.py
python3 test/proofs/backend/bounds_checks/check_backend_index_guard.py --source-only
```

Many checks accept `--source-only`, which compares the models with the compiler source without
running the prover. Many parity smokes in [`test/parity/`](../parity/) run single checks this way.
`shared_helpers/test_parity_smoke_source.py` tests a shared helper with `unittest`.

## Layout

The checks are grouped by the compiler area they cover: one folder per area and, inside it, one
folder per topic. Each topic folder holds at most 20 files, as [AGENTS.md](../../AGENTS.md) asks.
A check shares its folder with the models and helper modules it reads, so it finds them with
`HERE / "<name>"`, and models in one folder include each other with `include "./<name>"`. Two
groups of models are shared across folders, and the scripts name them by their repository path:

- `lexer/token_classification/parser_token_kind_projection.elisa`, the parser's token kinds, is
  included by token-classifier and operator models in `lexer`, `parser` and `semantic_type_checks`.
- `semantic_ownership/ownership_domain_laws/check_ownership_flow.py` admits 36 models; the twenty
  derived-state models among them fill `semantic_ownership/derived_state_rules`.

`shared_helpers/` holds the Python helpers that every check uses (`proof_product_gate.py`,
`source_guard_compat.py` and `parity_smoke_source.py`) together with their own checks. A check puts
that folder on Python's search path before importing them:

```python
SHARED_HELPERS = Path(__file__).resolve().parents[2] / "shared_helpers"
sys.path.insert(0, str(SHARED_HELPERS))
from proof_product_gate import require_current_product
```

Files kept their names when they moved into these folders, so `find test/proofs -name
check_<topic>.py` finds a check that an older note still places directly in this folder.

To add a check, put `check_<topic>.py` and its models into the topic folder that matches the
compiler area they cover. When that folder would grow past 20 files, start a new topic folder in the
same area and add a row for it below.

## `lexer`

The lexer: tokens and positions, the cursor, UTF-8 and Unicode identifiers, the line map, and character, number and keyword classification.

| Folder | Files | Covers |
|---|---|---|
| `token_constructors` | 16 | Token and position constructors, token-kind wire names and the numeric type-suffix grammar. |
| `cursor_and_comments` | 13 | The lexer cursor: end boundary, line/column/offset steps and comment-scanner progress. |
| `utf8_decoding` | 18 | The lexer's UTF-8 scalar decoders: sequence guards, payload bounds and scalar ranges. |
| `unicode_identifier_tables` | 9 | The generated Unicode identifier tables and the range proofs rendered from them. |
| `line_map` | 19 | The source line map: binary search bounds, cache overflow, path cache and path classifier, and the line-map offset behind source identities. |
| `characters_and_numbers` | 20 | Character-level scanning: the bounded character accessor, quoted input, source slices, #line digits and numeric literal classification. |
| `token_classification` | 10 | Token-kind classifiers over the shared parser token-kind projection: keyword table, driver token sets and the WASM storage keyword. |

## `parser`

The parser: operator precedence, literals, AST positions, contextual keywords and the owner identity of parser markers.

| Folder | Files | Covers |
|---|---|---|
| `operator_precedence` | 12 | Binary-operator precedence climbing, its classifier, the capacity-span parser and the chain budget. |
| `literals` | 14 | Integer and numeric literal decoding and f-string scanning in the parser. |
| `ast_positions` | 16 | Declaration, expression and statement positions and names in the sealed AST. |
| `keywords_and_markers` | 15 | Contextual keywords (header qualifiers, `where`, postfix `else`), machine-transition markers and the extern-bounds rewrite gate. |
| `marker_owner_identity` | 10 | Source-only checks that parser side-table markers (lambdas, branch hints, `new`, for-brace fields, static asserts) belong to their exact token, not to a line. |

## `semantic_ownership`

Ownership checking: the ownership-flow domain, bindings, typestate and linear resources, borrows and protocols.

| Folder | Files | Covers |
|---|---|---|
| `ownership_domain_laws` | 16 | The imported Boolean ownership-domain laws (joins, loop and for heads) and the protocol owner, authority and family laws, all admitted by check_ownership_flow.py. |
| `derived_state_rules` | 20 | The derived-state update laws (sources, snapshots, joins, loops); check_ownership_flow.py in ownership_domain_laws admits them. |
| `binding_flow_and_identity` | 13 | Ownership bindings: BindingId fact joins, exact-span lookup, identity, scope isolation and separation. |
| `protocol_declarations` | 6 | Whole-function `fulfills` diagnostics and the owner identity of protocol declarations, parameters and preconditions. |
| `typestate_and_linear_resources` | 14 | Typestate transitions and linear (affine) resources: call ownership, postconditions, reference widening, exit leaks and Boolean-literal branch facts. |
| `borrows_and_aliases` | 14 | Borrow paths, same-call argument exclusivity, binding capabilities, value threading and alias precedence. |
| `store_through_ast_walk` | 9 | Conservative store-through collection over runtime-value AST children, with its traversal-edge helpers. |

## `semantic_regions`

Memory regions: region-escape analysis, region annotations and parameters, view origins and growth summaries.

| Folder | Files | Covers |
|---|---|---|
| `escape_store_guards` | 15 | Region-escape store guards: extend, forwarded references, region parameters, global and auto stores, and outer-container growth. |
| `escape_value_transfer` | 15 | How region provenance travels with values: handle transfer, nested values, deeper regions, container element types and view-preserving methods. |
| `escape_stack_and_identity` | 13 | The lexical region stack (order, scan, destroyed regions) and the owner identity of region-escape and handler-capture decisions. |
| `region_annotations_and_owners` | 15 | Region annotations, known backings and region parameters, and source-only checks that region rows belong to their exact declaration. |
| `views_and_iterators` | 6 | View-return origin ordering and iterator-alias invalidation. |
| `growth_summaries` | 9 | Parameter growth summaries and the semantic API's default growth family. |

## `semantic_error_handling`

Error handling: `try`, `catch` and `raise`, ErrorSets and error unions.

| Folder | Files | Covers |
|---|---|---|
| `try_expressions` | 13 | `try` expressions: the enclosing-function index, callable and family resolution, static branches and fallback captures. |
| `catch_and_raise` | 8 | `catch` alias and static-branch lookup, `raise` imports and error-variant identity. |
| `error_sets_and_unions` | 14 | ErrorSet shadowing, wrapper returns, impl conformance and legacy syntax, and error-union discard and forwarding rules. |

## `semantic_declarations`

Declarations: generics, the associated-index checker, effects, function annotations and externs, global authority, modules, enums.

| Folder | Files | Covers |
|---|---|---|
| `generic_owner_identity` | 16 | Source-only checks that generic declarations, bounds and instantiations are found by exact declaration identity, including at #line 0. |
| `associated_index` | 13 | The associated-index checker: bound markers, impl scopes and name membership. |
| `effects` | 14 | Effect declarations, handlers and installs, atomic payloads, async entry points and the pool_await runtime marker. |
| `function_annotations_and_externs` | 18 | Function annotations (allowlists, @noalloc, deprecation, alignment text) and extern declaration rows. |
| `global_authority` | 12 | Mutable-global authority: binder origins, field chains, generic receivers, cast names and reserved permission names. |
| `modules_and_static_branches` | 16 | Module paths, lexical owners, private-module visibility, import aliases and the static-if branches that select them. |
| `enums_and_layout` | 15 | Enum refinement, tag indexes, foreign-enum validators, sparse SoA layout and the removed packed annotation. |
| `const_enum_storage` | 14 | Integer storage ranges of const-enum members, one model pair per storage type. |

## `semantic_type_checks`

Type checks: type names and annotations, pattern matching, collection element types, integer widths, constant arithmetic, operators, index bounds and contracts.

| Folder | Files | Covers |
|---|---|---|
| `type_names` | 17 | Scalar kinds, primitive and static-string type names, unknown types and qualified type paths. |
| `type_annotations` | 18 | Annotation side tables and policies, runtime carriers, default parameters, ghost fields and the char-classifier lint. |
| `pattern_matching` | 10 | Match scrutinees, scalar and string match arms, and variant aliases. |
| `collection_element_types` | 9 | Element and key types of sets, dictionaries and fixed-array literals. |
| `integer_widths` | 12 | Bit-int widths (endpoints, decimal steps, folds) and the signed integer literal window. |
| `constant_arithmetic` | 14 | Checked signed constant arithmetic (add, subtract, multiply, negate) and constant float casts. |
| `zero_division_and_ranges` | 15 | Constant division and modulo by zero, literal comparison ranges, and the AST effect-shape helpers those walks share. |
| `operator_policies` | 15 | Operator classification: comparison, shift, self-assignment, progress direction and the arithmetic operators allowed in asserts. |
| `index_bounds` | 17 | Index safety: NoBoundsChecks evidence, negative indexes, constant index division, fixed-array bounds and checked-get exemptions. |
| `assertions_and_intervals` | 11 | Assert proof holes, contradictory `requires` intervals and empty literal ranges. |
| `laws_and_signature_contracts` | 9 | Law subjects and the owner identity of signature contracts and `ensures` markers. |

## `semantic_infrastructure`

Semantic infrastructure: incremental compilation options and queries, the NameSet and the symbol table.

| Folder | Files | Covers |
|---|---|---|
| `incremental_options_and_queries` | 13 | Incremental compilation: semantic cache options and keys, Stage1 option projection and the query graph's generation refresh. |
| `name_set_growth` | 13 | NameSet load bounds across its growth steps. |
| `symbol_table` | 9 | Declaration-name position lookup, lexical block kinds and dense NodeKey roots. |

## `backend`

LLVM code generation: the C ABI, aggregate copies, literal encoding, DArray lowering, bounds and capacity checks, generics, annotations, error families, calls and regions, scalars, target settings and runtime symbols.

| Folder | Files | Covers |
|---|---|---|
| `c_abi_arm64_and_wasm` | 15 | C ABI aggregate arguments, returns and register shapes on arm64 and wasm. |
| `c_abi_x86` | 15 | C ABI on x86-64 (eightbytes, byval arguments, sret returns) and target selection. |
| `c_abi_classification` | 18 | Target-independent C ABI classification: HFAs, leaf kinds, plan shapes, size thresholds and declared parameter slots. |
| `aggregate_copies_and_aliasing` | 18 | Aggregate-copy rewrite barriers and noalias and alias-metadata rules. |
| `literal_escapes` | 18 | Decoding string-literal escapes: lengths, bounds, hexadecimal bytes and simple escapes. |
| `literal_unicode_and_numbers` | 19 | UTF-8 and surrogate-pair literal encoding, negative literals and decimal pattern parsing. |
| `darray_lowering` | 20 | DArray for-loop lowering: pointer walks, countdowns, push bounds and counted fills. |
| `bounds_checks` | 18 | Index, SoA row, slice, zip_map and reduce_sum bounds in generated code. |
| `capacity_and_reserve` | 18 | Capacity arithmetic: pre-reserve and u32 reserve bounds, node tables, capacity digits and function type pools. |
| `generics_and_name_lookup` | 19 | Generic instantiation tables and worklists, export alias cardinality, name chains and the StringView prefix comparator. |
| `annotation_lookup` | 14 | Annotation owner and pair buckets, packed-store indexes and the module identity of derived-state and variant-alias rows. |
| `error_families` | 19 | Error families and error unions in codegen: ordering, conflicts, callee resolution, variant admission and payload layout. |
| `error_union_rows` | 3 | Source-only guards for ErrorUnion rows chosen for overloads, captures and inferred `try`. |
| `calls_and_regions` | 20 | Direct-call arity, caller-region slots and policies, region ABI and scratch slots, and extern ensure selection. |
| `scalar_arithmetic` | 12 | Checked constant folding, signedness selection, the 32-bit multiply fallback and the CoreIR scalar guard. |
| `comparisons_and_booleans` | 10 | LLVM comparison predicates, range membership and unary `not`. |
| `target_and_types` | 19 | Target machine settings, metadata operands, opaque host sizes, optional representation, zero initialization and element strides. |
| `runtime_symbols_and_markers` | 18 | Runtime symbols, state markers, Stage0 scalar mangling, C-string terminators and atomic compare-exchange orders. |
| `static_if_and_task_groups` | 13 | Static-if branch selection in codegen and the submit task-group text scanner. |

## `easm`

The EASM assembly verifier: register flow, operand scanning, memory addressing, effects and layout, decimal parsing, control flow and contracts.

| Folder | Files | Covers |
|---|---|---|
| `register_flow` | 19 | EASM register masks, control-flow joins, width transfer, merge demand and call liveness. |
| `operand_scanning` | 19 | EASM text and operand scanning, operand arity and forms, argument spans, label lookup and 32-bit immediates. |
| `memory_addressing` | 14 | EASM memory bases, address-register widths, provenance transfer, displacements and stack slots. |
| `memory_effects_and_layout` | 15 | EASM memory and register effects, opcode access widths and layout arithmetic. |
| `decimal_parsing` | 18 | EASM checked decimal parsing: digit round trips, folds, checked add/sub and memory-size bounds. |
| `control_flow_and_contracts` | 12 | EASM branch and terminator classification, contract words, operation capabilities and the declaration-index parse state. |

## `driver`

The `elisac` driver: the project system's JSON scanner, paths and byte sets, the never-leak lint, the frontend IR, and the Python, WASM and C interfaces.

| Folder | Files | Covers |
|---|---|---|
| `project_json_scanning` | 15 | The project system's JSON scanner: cursor steps and bounds, string escapes and hex escapes. |
| `project_json_unicode` | 9 | JSON Unicode escapes in the project system: bounds, valid scalars and UTF-8 byte ranges. |
| `project_paths_and_includes` | 18 | Project paths (absolute, cleaned, equal), include resolution and spans, and source-graph deduplication. |
| `project_byte_classification` | 13 | Byte sets of the project system and driver: suffixes, whitespace, ABI-lint tokens and formatter digits. |
| `never_leak_lint` | 12 | The never-leak lint's CLI flags, environment values and report labels. |
| `frontend_ir_statements` | 18 | Frontend IR encodings of statements: expression, if, while, for, return and loop control. |
| `frontend_ir_declarations_and_types` | 18 | Frontend IR declaration tags and refusals, builtin and extern types, literals and patterns. |
| `frontend_ir_decoding` | 14 | Frontend IR decoding bounds and schema budget, zigzag varints, and the JSON span indexing they share. |
| `pymodule_type_policies` | 18 | Python module bindings: default containers, hashable and scalar types, type tables, struct field names and error helpers. |
| `pymodule_enum_visibility` | 5 | Source-only checks of enum import precedence and private visibility in Python module defaults, and export target identity. |
| `wasm_exports` | 9 | WASM export type classification, scalar WASM types and the TypeScript types emitted for them. |
| `c_interface_exports` | 13 | C headers for exported globals and parameters, @callconv names, C binding layout and export target identity. |

## `runtime_library`

The vendored runtime library: StringView search and indexing, hashing and dictionaries.

| Folder | Files | Covers |
|---|---|---|
| `string_view_search` | 18 | StringView search and trimming: contains, find-last, length normalization, path extension, stem, basename and dirname. |
| `string_view_indexing` | 18 | StringView indexing and slicing, borrowed byte ranges, C-string equality and hash extents. |
| `hashing_and_dictionaries` | 6 | Dictionary and set linear probing and the full-width scalar hash. |
