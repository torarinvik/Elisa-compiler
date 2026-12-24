# Included inside a module, by the programs beside this file.
struct Part:
    value: i64

def tripled(value: i64) -> i64:
    value * 3

def part_of(value: i64) -> Part:
    # A block of its own, with a blank line in it.
    if value > 10:

        return Part{value: 10}
    Part{value: value}
