# Structured concurrency

Use `nursery` for a batch of tasks that should finish before the surrounding code
continues. The nursery owns its worker pool, collects every unqualified `submit`,
waits for the tasks when its block ends, and then shuts the pool down.

```elisa
include "std:elisacore_runtime_concurrency.elisa"
include "std:elisacore_runtime_prelude.elisa"
include "std:collections.elisa"
include "std:elisacore_runtime_strings.elisa"

def visit(index: usize) -> usize:
    return index

def visit_all(count: usize) -> void:
    can Parallel:
        nursery workers(4):
            for i in 0..<count:
                submit visit(i)
```

The includes bring in the concurrency runtime that every block on this page
needs; the later examples leave them out. Include it through `std:`: a copy of
the standard library at another path is not trusted to join the block's tasks,
and the block is declined. Without the include, the program is refused: each runtime function a
block or a `submit` needs (`pool_new`, `task_group_new`, `pool_submit1`, ...) is reported as
undefined where it stands, and the `Parallel` effect alias is unknown. `workers` in `nursery workers(4):` is part of the
syntax, not a name: the nursery's pool has no name a program can spell, so the
body may read a local called `workers`. Any other word after `nursery` does not
open a nursery.

Start with `nursery:` to use the runtime's default worker count. Use
`nursery workers(count):` when the workload calls for a fixed worker count. The
count may be any integer expression, such as `workers(shape.rows / 2)`; it is
evaluated once, before the workers start. A `submit` inside a nursery returns no
task handle; its worker is joined before the block exits. Unqualified submissions automatically use the nursery's pool.
An explicit `submit[pool] work(arg)` remains a separate task handle, even when it names the
pool of a `nursery on(pool):`; it is not joined by the nursery. Await that handle or add it to a `TaskGroup`.

When a computation needs a value back, use a data-parallel helper such as
`each`, `par_map`, or `reduce`. These helpers partition the input, run a nursery,
and return only after its workers have joined. A reduction operation must be
associative and its identity must be a unit for that operation.

```elisa
def add(left: usize, right: usize) -> usize:
    return left + right

def total(values: Slice[usize]) -> usize:
    return reduce(values, 0.usize(), add)
```

A list comprehension marked `by par` maps in parallel and returns a new `darray`. Its
source can be a `darray` or an index range with `usize` bounds; a range is never turned
into an array of its indices first. Each worker fills several bands spread across the
result, so a range whose later indices cost more still keeps every worker busy.

```elisa
def square(index: usize) -> u64:
    (index * index).u64()

def squares(count: usize) -> darray[u64] can[Memory.Allocate, Abort.Panic, Parallel]:
    [square(index) for index in 0..<count by par]
```

The body works on a copy of each local around it, made anew for each value. A change of that copy
would be lost, so it is refused, and so it is in the body of a lambda. What a reference leads to is
shared: a counter for all workers is an `AtomicCell` that the function with the `by par` takes as a
reference:

```elisa
def next_turns(next: mutable AtomicCell[i64]&) -> darray[i64] can[Memory{Allocate,Release}, Abort.Panic, Parallel]:
    [atomic_fetch_add_acqrel(next, 1) for _ in 0..<8 by par]
```

A store to an element, `list[0] <- 1`, reaches the elements of the list outside. Two workers must not
write to the same element. `fill(&list, place)` is refused even where `fill` only writes elements, as
its signature does not say so; give a `mutable view` of them, `fill(list[:], place)`.

A `pool` or `nursery` block that leaves its pool idle sets the workers aside, and the next
block of the same width takes them over, so blocks opened one after another do not each
spawn threads. A pool made with `pool_new` is not set aside: `pool_shutdown` joins its workers.

Use `nursery on(pool):` when a caller-owned pool should serve multiple batches.
Each block joins its unqualified `submit` calls while leaving the pool alive for the
caller. An explicit `submit[pool] work(arg)` still returns a task handle that must
be awaited or added to a `TaskGroup`:

```elisa
def submit_batch(pool: mutable ThreadPool&, count: usize) -> void:
    can Parallel:
        nursery on(pool):
            for i in 0..<count:
                submit visit(i)
```

Use `TaskGroup` directly when you need to choose the group creation or wait point
yourself. Add only the submissions that should be joined at that point:

```elisa
def run_group() -> void:
    can Parallel:
        pool: mutable ThreadPool = pool_new(4)
        group: mutable TaskGroup = task_group_new()
        first: Task[usize, Pending] = submit[pool] visit(1.usize())
        second: Task[usize, Pending] = submit[pool] visit(2.usize())
        task_group_add(group, move first)
        task_group_add(group, move second)
        wait all group
        pool_shutdown(&pool)
```

Adding a task consumes its handle, and `wait all` discards its result. Keep
individual handles and await them when their results are needed; use `par_map` or
`reduce` for common bulk-result patterns. The pool's owner remains responsible for
shutting it down after all work has joined.

Pass values that are safe to transfer to a worker. The compiler checks thread
shareability and whether borrowed storage stays valid until the nursery or task
group joins. A worker's argument is copied, so it may not hold a `darray` or
`dict`, whatever region it lives in: the copy would share the container's backing
buffer with the submitting code. A view into a program-lived `global region`, or a
string literal, may be passed freely. Moving owned job data into a worker is the usual choice when that
data must not be accessed concurrently by the caller.

## Lending storage to workers

A worker submitted inside a nursery may borrow a read-only view of storage
declared before the nursery: a slice or `as_sview()` of an array whose elements
hold no reference, a view parameter, or an immutable view taken from either.
The nursery joins its workers before its block ends, so the storage outlives
every reader and nothing is copied:

```elisa
def total(values: view[f32]) -> i64:
    sum: mutable f32 = 0.0
    for value in values |sum|:
        sum <- sum + value
    return sum.i64()

def total_suffixes() -> void:
    can Parallel, Memory.Allocate, Abort.Panic:
        data: mutable darray[f32] = [1.0, 2.0, 3.0]
        data.push(4.0)
        nursery workers(4):
            for start in 0..<4.usize():
                submit total(data[start:4])
        data[0] <- 0.0
```

Until the join the storage is shared with the workers, so the nursery body must
not write it after the submit that lends it, nor anywhere in a loop of the body
that also submits it: the loop's next pass runs beside the worker an earlier
pass started. Write it before the first submit or after the block. Assignments,
element stores, growth such as `push`, moves, and `lmut` or mutable-reference
arguments all count as writes, and the compiler names the submit a write races
with:

```text
"data" is read by a worker submitted at line 12 until the nursery ends; writing it
here races with that worker. Finish the writes before the submit, or after the
nursery block
```

Storage declared inside the nursery is not lent: it may be gone before the join.
A worker never receives a mutable reference or a mutable view, since every
worker a loop submits would receive the same one; share counters through
`AtomicCell`. A task submitted with `submit[pool]` is not joined by any block,
so it borrows nothing.

A worker may return nothing when it is submitted for its effect, such as adding to
an `AtomicCell`. Submit it in a nursery, a task group or a pool block, which joins
it; there is no result to bind or await.

## Queues between threads

`BoundedQueues`, from `std:bounded_queues.elisa`, hands items from some threads to others without
ever holding more than it was given room for. Whoever offers an item is told at once whether it was
taken, so a slow receiver shows itself as `Full` and not as memory that fills up:

```elisa
include "std:elisacore_runtime_prelude.elisa"
include "std:bounded_queues.elisa"

struct Reading:
    number: u64

# Adds up the numbers and bytes of all readings until the queue is closed.
def summing(readings: BoundedQueues::BoundedQueue[Reading]) -> u64 can[Sync{Lock,Unlock,Wait}, Memory.Allocate, Abort.Panic]:
    while BoundedQueues::take(readings, &bytes) is reading |bytes: darray[u8] = [], sum: u64 = 0| -> sum:
        sum <- (total + byte.u64() for byte in bytes with total: u64 = sum + reading.number)
```

- `opened(items, bytes)` makes a queue for so many items with so many bytes in all. An item is a
  value of a fixed size that owns no memory and refers to none, and the bytes offered with it are
  copied in and out. The queue is a handle that may be submitted to a worker.
- `offer(queue, item, bytes)` answers `Taken`, `Full`, `Closed`, or `TooLong` for bytes that no
  empty queue has room for. It waits for the lock alone.
- `take(queue, bytes)` waits for the oldest item and gives null once the queue is closed and empty.
  `take_within(queue, bytes, microseconds)` also gives null when the time is over, which setting the
  wall clock does not change; with 0 it only looks.
- `close(queue)` wakes everyone who waits. `released(queue)` gives the memory back, after the last
  thread that had a copy is done, which the end of a nursery shows.
