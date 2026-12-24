# Python extensions

An Elisa source file with an `export pymodule` declaration can be compiled
into a CPython extension with a typed `.pyi` interface. This example builds
the repository's `fastmath` fixture for the selected Python interpreter.
Install that interpreter's CPython development headers before building.

```sh
mkdir -p build/python
PYTHON_BIN=python3 scripts/elisac_stage1.sh -emit pymodule-so \
    -o build/python/fastmath.so test/repro/python_modules/exports_and_names/pymodule_export.elisa
PYTHONPATH=build/python python3 -c 'import fastmath; print(fastmath.add(20, 22))'
```

A read-only `view[py::Object]` parameter borrows an immutable tuple of
object references through result conversion. Exact tuples reuse their
storage. Other iterables are snapshotted so replacing list entries during
a callback cannot invalidate the view. The objects themselves remain shared.

For two opaque `py::Object` handles, `==` and `!=` compare object identity
(Python `is` and `is not`). Neither operation invokes Python equality.

Compile with the same Python version that will import the module. The
output file name need not carry CPython's ABI tag, so the module itself
checks the interpreter: importing it into a Python whose major and minor
version differ from the headers it was built with raises `ImportError`.
To generate only the interface, use `-emit pymodule-pyi` with a `.pyi`
output path.

When building an extension from separate objects, link the matching Elisa
runtime once. Its arena caches and locks are shared by the module's collection
operations and the wrapper that releases each call's temporary storage.
The `pymodule-so` driver handles this link automatically.

A module that calls a library, through `extern` functions, names it with
`-l` and the folder it is in with `-L`. `-link` hands the linker anything
else, such as `-link "-framework Accelerate"`. On Linux a module that calls a
function which nothing defines is refused with the function's name; macOS looks
every name up when the module is imported.

The interface declares every record of the unit's own sources. A record of the
standard library is declared only where an exported function or constant
reaches it, through a parameter, a result or a field of a declared record.

## Nested integer arguments

On GIL-enabled CPython, a module with `__elisa_stable_i64_rows__ == 1`
accepts a list or tuple of list or tuple rows directly for top-level
`darray[darray[i64]]` and `darray[darray[i64?]]` arguments. Use the exact
built-in container types. When an element could call Python through
`__index__`, the binding snapshots the row references and mutable rows
before the first callback. Earlier exact integers are already copied into
native storage. This is a shallow snapshot. Changes
to an index object's own state can still affect its conversion. Exact
integers and missing optional values need no intermediate Python copies.

## Blocking and concurrent calls

Mark an exported Elisa function with `@python_release_gil` to release CPython's
global interpreter lock (GIL) while its native body runs. Imports, argument
conversion, result conversion, error construction and cleanup execute with
the GIL held. Unmarked exports retain the GIL across the call.

The annotation asserts that the function and everything it invokes can run
concurrently and without CPython's C API. The caller must synchronize any
shared mutable state and keep borrowed input buffers and containers unchanged
for the duration of the call. Apply the annotation to blocking native I/O or
computation that satisfies this contract. Direct Elisa and C callers keep their
ordinary calling convention.

## Type conversion

Use records for structured results rather than packing unrelated values into
numeric arrays. A function returning `Result?` maps to a Python
`Result | None`; `Result` is a generated `TypedDict` with named fields.
Supported scalar, text, nested-record and array fields use the ordinary record
converters. Arrays become independently owned lists, including nested rows;
text becomes `str`, and Python object fields retain their references. Conversion
finishes before temporary native arenas and input owners are released.
The module holds the structs that its exports reach: those of parameters and
results, of errors' payloads, and of the fields and elements of these. Python
knows each by its bare name, so two reached structs may not share one; a struct
that no export reaches may have any name.
A function returning `Result error[Failure]` produces the same record on
success and raises the generated `Failure` exception on error. The wrapper
checks the status before reading any fields of the success record. The
exception's `variant` is the name of the variant raised, such as `"Empty"`
for `Failure.Empty`, and its `code` the variant's position in the
declaration plus one. The class's `variants` holds the family's variant
names in declaration order, so `Failure.variants[code - 1]` names a code an
Elisa function returned as a value; `ElisaError.variants` is empty. For an
error family with one payload field and fieldless variants, exceptions for
the fieldless variants have `payload = None`. A function may raise several
enums, `error[First, Second]`, or some variants of one, `error[First.Missing]`;
Python then gets the exception of the enum that declares the error, also
where the set names it by an alias, and `code` counts in that enum. A
variant that carries a value can be raised only by a function whose
`error[...]` names its enum alone and whole: the generator refuses the
others and names the variant. An exception has the name of its enum. Where
the functions of one module raise enums of the same name from several Elisa
modules, each gets its module in front: `Reader::Failure` is then
`Reader_Failure`. Optional results use `None`
for successful absence. Nullable record
inputs and nullable record-valued fields are not yet supported.

Python has no 16-bit float, so an exported function cannot take or return an
`f16`: building the extension stops with an error naming the function. Export
an adapter that converts to and from `f32` instead.

A parameter `value: T? = null`, where `T` is a number, `bool`, an enum or a
text, may be left out in Python or given as `None`.

An enum, as a parameter, a result, a record field or a list element, crosses as
the integer it is stored as, range-checked against that integer type: `i32` for
a plain enum, and for a const enum the type it is declared `of`. A const enum
declared without one is refused, since it may be narrower than any type of C.
Write an enum with its module path, `Activation::Kind`, to name one module's
enum where another module declares an enum of the same name. The path names the
enum in any `extend` of that module as well, and a view field of such an enum
takes a buffer of its integer type.

Text inputs accept `str` or UTF-8 `bytes`, including inside records and
containers. Invalid UTF-8 is rejected before calling native code. `cstr`
rejects embedded NULs; `sview` preserves them. Nullable text also accepts
`None`. Generated converters call Elisa's text helper explicitly, leaving
the CPython API unchanged and avoiding redundant Unicode validation.

Native collection methods require the standard-library collection helpers in
scope. Text set queries support `set[cstr]` and `set[sview]`. String-view keys use
length-aware byte-content hashing and equality, preserving embedded NULs.
Borrowed key storage must remain alive and unchanged while the set uses it.

Numeric read-only views borrow compatible C-contiguous, natively aligned
buffers. A buffer with several dimensions is read in row-major order, as one
run of its elements. Other sequences and incompatible read-only buffers are
converted into temporary native storage. Mutable numeric views require a
writable buffer with matching type, layout and alignment, since copying would
discard updates. Rejected borrows release the buffer before conversion or error.

Generated annotations describe numeric view inputs as `Sequence[T] | Buffer`
and writable view inputs as `Buffer`. This accepts NumPy and other buffer
exporters without widening writable arguments to `Any`. Element format,
rank, contiguity, alignment and write permission remain runtime constraints.
The stubs use `collections.abc.Buffer` on Python 3.12+, and the official
`typing_extensions.Buffer` backport under a type-checking-only import for
older Python targets. Native module imports gain no backport dependency.

A record field declared as `view[f32]` (or another supported numeric element
type) borrows a compatible buffer too, and is converted otherwise. The
binding reads the mapping entry or property once per field. If it needs to
copy a sequence, it converts that same value. A conversion error identifies
the field and the failing element, for example `[0].values[2]`.

A record field declared as `mutable view[f32]` (or another supported numeric
element type) borrows the caller's writable buffer for the duration of the
native call. Pass the buffer as a mapping value or an object attribute.
Updates are visible immediately in the original storage. Field conversion
checks format, alignment, rank and contiguity before entering native code.
If a list or incompatible buffer is supplied, the TypeError identifies the field
and its required native element type.
An object can also expose a nested record through a read-only Python property.
For example, a layer's `state` property can return an object whose `weights`
attribute is an `array('f')`. The generated input protocol accepts that object
and Elisa can update the elements through the writable buffer.

A call may not write memory that another of its arguments reads or writes.
Elisa refuses that among its own callers, and each generated wrapper checks
it for Python: after converting the arguments it compares every borrowed
buffer, top-level views and record fields alike, and raises `ValueError`
naming the two arguments when one that the call writes overlaps another.
Passing one buffer twice and passing two overlapping `memoryview` slices are
both refused; arguments that are only read may share memory.

### Copying dense float rows

Include `"std:python_rows.elisa"` in a Stage1 CPython extension to use
`PythonRows::copy(rows, width, values)`. Supply an exact list or tuple
of nonempty, equal-width built-in tuples of finite built-in floats and
a private mutable FP64 view with exactly one slot per element. The
function fills the view in row order without invoking conversion hooks.
It returns false on empty input, a shape mismatch or an invalid element.
Discard the entire output on failure because a prefix may have been written.

Use `PythonRows::matrix(rows, count, width, values)` for an explicit
positive row count. Width zero is valid for rows of empty tuples and
a zero-length destination. `PythonRows::column(source, values)` accepts
a flat, nonempty list or tuple of finite built-in floats. Both check exact
container types and the full destination length before copying.

Keep the GIL on this path. On free-threaded CPython the copy holds the
outer container's critical section. The module emitter supplies the C
accessors when the declaration is present. Standalone Elisa kernels
can take the populated view directly and omit this Python-only include.

## Callable parameters

A parameter of a function type, such as `step: fn(i64) -> i64`, takes a
Python callable, typed `Callable[[int], int]` in the interface. Its
parameters and result may be `i64`, `f64`, `bool` or `py::Object`, and its
parameters may also be numeric views, `view[T]` or `mutable view[T]`. An
exception the callable raises, or a result of the wrong type, stops Elisa
from calling it again and reaches the caller of the exported function.

A view reaches the callable as a `memoryview` of the element's format
(`"B"` for `u8`, `"d"` for `f64`) over a copy of the numbers in Python's
memory. A `view` is read-only. A `mutable view` is writable, and what the
callable writes is copied back into Elisa's memory when it returns without
raising; a callable that resizes the memory raises `ValueError`. Since
nothing the callable is given points into Elisa's memory, it may keep the
`memoryview` or a slice of it; writes after it returns stay its own.

## Classes

`class Public = Type` in an `export pymodule` body exports the struct `Type`
as an opaque Python class `Public`. Each object owns one native value, stored
inside the object, so no call copies or converts it:

```elisa
struct History:
    memory: owned region
    values: mutable darray[f64] @memory

def history() -> History:
    region memory(4096)
    values: darray[f64] @memory = []
    History{memory: move memory, values: move values}

def record(history: mutable History&, value: f64) -> void:
    history.values.push(value)

def length(history: History&) -> usize:
    history.values.count

export pymodule storage:
    class History = History
    fn history
    fn record
    fn length
```

A function that returns `Type`, or `Type error[E]`, returns a new object.
Python cannot make one any other way: calling the class raises `TypeError`.
A parameter's type decides how the call reaches the value:

- `Type&` borrows it to read. Several calls may read one object at once.
- `mutable Type&` borrows it to write, and no other call may borrow it until
  this one returns.
- `Type` moves it out: the callee owns the value, and the object is left
  empty.

A borrow lasts until the call returns, so it also covers callbacks into
Python. Passing an object of another type raises `TypeError`. Passing an
empty object raises `ValueError`. Borrowing an object that another call in
progress holds raises `RuntimeError`. That covers one object passed twice
when either argument writes, and a callback that passes back an object the
call is writing.

When Python collects an object that still holds its value, the regions and
packages that the value owns are freed, as when such a local goes out of
scope. A class value lives longer than any call, so it may hold only numbers,
fixed arrays of numbers, structs that obey the same rule, `owned region`
fields, containers annotated with one of the value's own regions, and fields
tied to a region parameter of the struct ([Kept buffers](#kept-buffers)). A
field that keeps other storage is refused at export: a view, text, a
`py::Object`, a callable, or a container that would grow in a call's
temporary arena.

A function may build its result, or the value of its error, in memory of the
call. The wrapper lends that memory as a last argument, copies the result or
the error into Python objects, and frees it. The compiler records for each
export how many arguments the wrapper passes, builds the library's function by
that record, and refuses the unit if the two differ.

The memory of a call that returns a class value goes with the object: the value
takes it into the region that it owns, and frees it with that. What a function
builds before it opens that region is therefore there for as long as the object,
as it is for a caller in Elisa.

The wrapper gives every buffer and converted container back when its call
returns, once the result is a Python object: a record, text or view that the
function built is copied first. A function that takes a class by `mutable` reference therefore takes
no other argument whose memory the class could keep: a view, text or record of
views when the class holds any of those, a list, dictionary or set when the
class holds a growable container. Such an export is refused. Pass what the
value must keep to the function that makes it, or write it into a
[lent buffer](#lent-buffers). The function that makes the value stores a clone of it, or
builds it in the value's region: [what a holder keeps of a caller outside
Elisa](../language/memory_and_ownership/regions.md#what-a-holder-keeps-of-a-caller-outside-elisa).
Each class is listed under `classes` in the manifest and
declared as a `@final` class in the interface. Its struct is not also
declared as a record.

### Lent buffers

A class can lend Python its own memory. Mark a function `@python_lend`, give
it the class by reference as its only parameter, and return one of the
value's view fields:

```elisa
struct Signal:
    memory: owned region
    values: mutable view[f32] @memory

@python_lend
def samples(signal: mutable Signal&) -> mutable view[f32]:
    signal.values

export pymodule lending:
    class Signal = Signal
    fn samples
```

`samples(signal)` returns a `memoryview` of the numbers themselves, with the
element's format (`"f"` for `f32`, `"q"` for `i64`). Nothing is copied: what
Python writes, the next native call reads, and what a native call writes shows
in every view already handed out. A `view` result is read-only in Python; a
`mutable view` result is writable and needs a `mutable` class parameter.

The field must be a view annotated with a region the value owns. A view has a
fixed extent and a region returns none of its memory before it is destroyed,
so the memory stays where it is for as long as the object holds its value. A
container is refused, since it moves when it grows; so is any body other than
the one field.

Each view keeps its object alive. While any buffer of an object is lent, a
call that would move the value out of it raises `RuntimeError`; calls that
read or write the object are unaffected. Such calls hold the interpreter lock,
so Python never touches the memory while Elisa does. For that reason
`@python_release_gil` is refused on every function that takes a class with a
lender, and on the lender itself. The manifest marks a lender with
`"return_buffer": "memoryview"`.

### Kept buffers

A class can keep the buffers Python passes to the function that makes it, so
that later calls use them without converting them again. Give the struct a
region parameter and tie its views to it; the function that makes the value
names the same region on its parameters and its result:

```elisa
struct Bound[@python]:
    weights: mutable view[f32] @python
    inputs: view[f32] @python

def bind[@r](weights: mutable view[f32] @r, inputs: view[f32] @r) -> Bound[r]:
    Bound{weights: weights, inputs: inputs}

def step[@r](bound: mutable Bound[r]&, rate: f32) -> void:
    for index in 0..<bound.weights.len |bound, rate|:
        bound.weights[index] <- bound.weights[index] + rate * bound.inputs[index]

export pymodule training:
    class Bound = Bound
    fn bind
    fn step
```

`bind(weights, inputs)` copies nothing. The object keeps every buffer its
arguments lent, directly or inside records and lists of records, until Python
collects it or a call moves its value out. Meanwhile Python cannot resize
those arrays (`BufferError`), and each side sees what the other writes.

- Every argument of such a function is a number, a buffer, a record, or a
  list of records. An argument that would be copied (a list of numbers where
  a view is expected) raises `TypeError`, since the copy would last for the
  call alone.
- A later call may pass buffers of its own. One that shares memory with a kept
  buffer raises `ValueError` when either of the two is written.
- The views can be written through any reference, so every call borrows the
  object alone, and holds the interpreter lock: `@python_release_gil` is
  refused.
- The region has an arena that the object owns. What a function builds in the
  region, or grows in the value, is freed with the object.
- A function with a region parameter takes or returns exactly one such class.

The compiler checks the same rule inside Elisa: a view parameter with no
region cannot be stored in a field tied to a region, only one annotated with
that region can.
