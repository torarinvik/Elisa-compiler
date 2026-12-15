protocol Reader:
    def read(self: Self&) -> i64

struct Item:
    log: mutable i64&
    value: i64

def __drop__(item: Item) -> void:
    item.log[0] <- item.log[0] * 10 + item.value

impl Reader for Item:
    def read(self: Self&) -> i64:
        self.value

def consume(reader: owned dyn Reader) -> i64:
    reader.read()

struct Holding[Value]:
    first: Value
    second: Value
