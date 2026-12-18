"""Run against a compiled pymodule_shared_memory fixture on PYTHONPATH."""
from array import array

from shared_memory import add, copy, copy_groups, copy_twice


def refused(call, *arguments: object, names: tuple[str, str]) -> None:
    try:
        call(*arguments)
    except ValueError as error:
        assert all(f"'{name}'" in str(error) for name in names), error
        assert "share" in str(error), error
    else:
        raise AssertionError(f"expected {names} to be refused as shared memory")


def main() -> None:
    left, right, total = array("q", [1, 2]), array("q", [10, 20]), array("q", [0, 0])
    add(left, right, total)
    assert list(total) == [11, 22]
    # Two arguments that only read may share memory.
    add(left, left, total)
    assert list(total) == [2, 4]
    refused(add, total, right, total, names=("left", "total"))
    refused(add, left, memoryview(total)[0:2], memoryview(total)[0:2], names=("right", "total"))
    # Views of one buffer that overlap in part are refused; ones that touch only are not.
    numbers = array("q", [1, 2, 3, 4, 5])
    refused(add, memoryview(numbers)[0:2], right, memoryview(numbers)[1:3], names=("left", "total"))
    add(memoryview(numbers)[0:2], right, memoryview(numbers)[2:4])
    assert list(numbers) == [1, 2, 11, 22, 5]
    numbers.append(6)  # Refused and accepted calls released their exports.

    source, target = array("q", [7, 8]), array("q", [0, 0])
    copy({"read": source, "written": target})
    assert list(target) == [7, 8]
    refused(copy, {"read": target, "written": target}, names=("pair", "pair"))
    again = array("q", [0, 0])
    copy_twice({"read": source, "written": target}, again)
    assert list(again) == [7, 8]
    refused(copy_twice, {"read": source, "written": target}, target, names=("again", "pair"))
    refused(copy_twice, {"read": again, "written": target}, again, names=("again", "pair"))
    # Repeated readers are legal across the inline and heap-backed checks.
    for count in (47, 48, 49, 191, 192, 193, 255, 256, 257, 512):
        targets = [array("q", [0, 0]) for _ in range(count)]
        pairs = [{"read": source, "written": out} for out in targets]
        copy_groups(pairs[:-1], pairs[-1:])
        assert all(out == source for out in targets)
        targets[0][0] = 91
        refused(copy_groups, pairs[:-1], [pairs[0]], names=("first", "second"))
        refused(copy_groups, pairs[:-1], [{"read": targets[0], "written": targets[-1]}],
                names=("first", "second"))
        refused(copy_groups, pairs + [pairs[0]], [], names=("first", "first"))
        # Partial overlap across different starts must also stop all writes.
        storage = array("q", [1, 2, 3])
        refused(copy_groups, [*pairs, {"read": source, "written": memoryview(storage)[1:]}],
                [{"read": memoryview(storage)[:2], "written": again}], names=("first", "second"))
        assert list(storage) == [1, 2, 3]
        assert targets[0][0] == 91
        for out in targets:
            out.append(0)
    # A short nested reader must not hide the end of an earlier long read.
    for count in (1, 64, 256):
        data = memoryview(array("q", range(8)))
        first = [{"read": data[:6], "written": array("q", [0]) * 6}]
        first.extend({"read": data[1:2], "written": array("q", [0])} for _ in range(count))
        copy_groups(first, [{"read": source, "written": data[6:]}])
        assert list(data[6:]) == list(source)
        before = list(data)
        refused(copy_groups, first, [{"read": source, "written": data[5:7]}], names=("first", "second"))
        assert list(data) == before
    # Interleave adjacent readers and writers across one allocation. Reverse
    # request order so the sweep must follow the sorted buffer after each pass.
    for stride in (2, 257):
        backing = array("q", [0]) * (stride * 256)
        view = memoryview(backing)
        pairs = []
        for index in reversed(range(256)):
            start = index * stride
            backing[start] = index + 1
            pairs.append({"read": view[start:start + 1], "written": view[start + 1:start + 2]})
        copy_groups(pairs, [])
        assert list(backing[1::stride]) == list(range(1, 257))
        refused(copy_groups, pairs, [{"read": view[1:2], "written": again}], names=("first", "second"))
        pairs.clear()
        view.release()
        backing.append(0)
    target.append(0)
    again.append(0)


if __name__ == "__main__":
    main()
