# Regions

A region is a block of memory that is freed all at once. Regions are how a program says
where its containers live and when they are released. The `Arena` type and an `in OWNER:`
block over a region are internal to the standard library. Both compilers refuse them in
user code, which names regions instead.

## A region block

`region NAME(BYTES):` opens a region for the statements indented under it and frees it
when they finish. `BYTES` is the first block's size; the region grows as needed.

```
for row in rows |total: i64 = 0| -> total:
    region scratch(4096):
        parsed: darray[i64] @scratch = parse_numbers[scratch](row)
        total <- total + parsed.count.i64()
```

A region block inside a loop is created once and reset on each pass, so the loop does not
return memory to the system every iteration. A region block is a statement and does not
yield a value.

## What lives in a region

A container takes its region from its destination (see
[where container literals and comprehensions allocate](container-literal-regions.md)).
Inside a region block that is the block's region, with these exceptions:

- a local annotated `@NAME` lives in the region it names;
- a value pushed onto a container is built in that container's region;
- a call assigned to a struct local declared before the block builds its result in that
  local's region, so the result outlives the block:

  ```
  event: mutable Event = Event{position: 0, value: []}
  region scratch(4096):
      event <- event_of[scratch](position, row)
  events <- events.push(event)
  ```

  Only what `event_of` allocates in `scratch` is freed with the block.

Storing a value of a region into something that outlives the region is rejected.

## Region parameters

A function that allocates in a region of its caller's choosing declares a region
parameter, and the caller names the region in brackets:

```
def parse_numbers[@r](text: view[u8]) -> darray[i64] @r:
    numbers: mutable darray[i64] @r = []
    ...
    numbers

parsed: darray[i64] @scratch = parse_numbers[scratch](row)
```

The return type states which region the result lives in. A result whose type names no
region lives in the caller's destination, so it may not contain a buffer of a region
parameter:

```
def event_of[@r](position: i64, text: view[u8]) -> Event:
    parsed: Parsed[r] = parse[r](text)
    Event{position: position, value: parsed.digits}    # rejected: `value` would live in r
```

Copy the buffer into the result (`value: [byte for byte in parsed.digits]`) or tie the
return type to the region. A function passes its region parameter on by naming it again:
`parse[r](text)`.

## A region that a value owns

A bare `region NAME(BYTES)` opens a region for the rest of the enclosing block. Moved
into a struct field of type `owned region`, it lives as long as that value, and the fields
annotated with the region field's name live in it:

```
struct Holder:
    memory: owned region
    values: mutable darray[i64] @memory

def open() -> Holder:
    region memory(4096)
    values: darray[i64] @memory = [1, 2, 3]
    Holder{memory: move memory, values: move values}
```

Growing `holder.values` allocates in the holder's region. The region is freed once, by
`destroy holder` or when the holder goes out of scope. The holder is move-only, and a
value read out of its region may not be used after the holder is destroyed.

## Where a function builds its values

A function builds each value in the region of whatever keeps it:

- its result, in the region the caller gives for the result;
- what it adds to a container of its caller, in the region that container grows in;
- what it stores in a field of a holder, in the region the holder owns, whether the holder
  is a parameter, a local that the function returns, or the binding of `if holder is live:`;
- what a literal keeps that takes over a region, `Holder{memory: move memory, ...}`, in that
  region, if it was built after `region memory(...)` and nothing else keeps it.

The form of the program does not change this. A value may get a name first, with or without a
type, come out of a tuple, a loop or the arm of a `match`, or pass through functions that only
store it: `put_items(&table.row, counted(100))` builds the array in the region of `table`.

These regions are independent. In

```
def added(rows: mutable darray[Row]&, items: darray[i64]) -> darray[i64]:
    rows.push(Row{items: items.clone()})
    [item * 2 for item in items]

doubled: darray[i64] = added(&holder.rows, items)
destroy holder
```

the clone lives in `holder`'s region and `doubled` in the caller's, so `doubled` may be used
after `holder` is destroyed.

A value that two places keep is built once, in the region of the holder or container. The
other place then depends on that region, and so does the caller: if `added` returned the
array that it also pushed, `doubled` could not outlive `holder`. The compiler follows this
through calls and refuses a program in which a region would end too early:

- a function that returns storage from the region of one of its own holders;
- a value that is used after the holder it was stored in is destroyed, given away or left
  with the block or the loop iteration that declared it, or that was built in a region which
  the holder took over;
- a value built before the holder it is stored in was opened, when the holder leaves the
  function.

Store or return a copy, made with `.clone()`, or open the holder first.

### What a holder may keep

A field that lives in the region of its holder keeps only what stands in that region, or in
storage that outlives the holder:

```
struct Table:
    memory: owned region
    row: mutable Row @memory

def opened(row: Row) -> Table:
    region memory(4096)
    Table{memory: move memory, row: row}            # refused: `row` is the caller's
    Table{memory: move memory, row: row.clone()}    # its arrays stand in `memory`
```

Nothing tells how long the arrays of a parameter last, so the first line is refused, whoever
calls the function: a caller in C or Python lets them go when the call returns. This holds for
every array, view and reference in the value, also inside a struct, a tuple, an optional or the
payload of an enum, and for every way into the field: a literal, an assignment to the field or
to a part of it, `with`, an element added to a container there, and a function that stores its
argument. No copy is made silently.

A holder that ends with the function may keep a parameter, which lasts longer. So may any
holder where the parameter names a region of the program (`row: Row @source`). What one field
of a holder keeps may move to another field of the same holder.

### Storage reached through a reference

A call may give a reference to a holder that no local names, for example one made from an
address that C code keeps. What grows through the reference, or through one to a part of the
holder, grows in the region that the holder itself owns. A value that is stored there is built
before the holder is reached, so the holder needs a name first:

```
holder_at(address).values.push(1)

holder: mutable Holder& = holder_at(address)
holder.values <- [1, 2, 3]                    # refused for `holder_at(address).values`
```

Without a holder, a place that only a call leads to says nothing about its region. A
function that allocates a value and leaves it there would free it when it returns, so the
store is refused, also when another function does the storing:

```
row_at(address).items <- [1, 2, 3]            # refused
```

Mark the field with the region of its holder (`row: Row @memory`), or build the value in a
region of the caller:

```
def fill_at[@r](address: uintptr):
    items: darray[i64] @r = [1, 2, 3]
    row_at(address).items <- items
```

The region parameter is taken to last as long as the place. What allocates nothing, such as
an empty array or a value that the caller passed in, may be stored without one. Growing a
container at such a place is refused, and so is growth through a reference that was given
another referent: declare a new one instead.
