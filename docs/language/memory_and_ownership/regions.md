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

A function that takes the holder as a parameter and stores a new container in such a
field, as in `holder.values <- fresh`, builds what it allocates in the holder's region, so
the stored container lives as long as the holder. Its other temporaries then live there
too, unless they provably stay in the function. A function that stores new containers in
two holders is refused, because no one region suits both: split it into one per holder.
