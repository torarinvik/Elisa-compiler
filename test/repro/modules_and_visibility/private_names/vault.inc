# What the programs beside this file include: a module with a private name of each kind.
module Vault:
    public:
        struct Kept:
            value: i64

        def opened(value: i64) -> i64:
            value.doubled()

        module Shelf:
            public:
                def reached(value: i64) -> i64:
                    value.doubled()

    private:
        const SECRET: i64 = 7

        struct Hidden:
            value: i64

        const enum Mode of i64:
            High = 3

        enum Shape:
            Round(size: i64)

        def doubled(value: i64) -> i64:
            value * 2

        def same[T](value: T) -> T:
            value

        def size(text: view[u8]) -> i64:
            text.len.i64()
