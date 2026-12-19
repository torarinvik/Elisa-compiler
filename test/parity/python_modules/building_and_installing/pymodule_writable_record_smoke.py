"""Run against a compiled pymodule_writable_record fixture on PYTHONPATH."""
from array import array
from types import SimpleNamespace

from writable_record import transfer, update


def check_records(count):
    data = array("f", range(200))
    view = memoryview(data)
    # Shared reads, touching writes and zero-length slices are legal.
    records = [dict(source=view[:8], target=view[i:i + 2]) for i in range(8, 8 + 2 * count, 2)]
    records.append(dict(source=view[9:9], target=view[:0]))
    middle = count // 2
    assert transfer(records, []) == transfer(records[:middle], records[middle:]) == count + 1
    for field, overlap in (("target", view[9:11]), ("source", view[9:11]),
                           ("target", view[7:8]), ("target", view[8:10])):
        invalid = records[:-1] + [dict(records[-1], **{field: overlap})]
        for first, second in ((invalid, []), (invalid[:middle], invalid[middle:])):
            try:
                transfer(first, second)
            except ValueError as error:
                assert "shares memory" in str(error), error
            else:
                raise AssertionError("overlapping borrow accepted")


def main():
    # Two nonempty spans per record, including both sides of the scratch limit.
    for count in (4, 48, 49, 80):
        check_records(count)
    values = array("f", [2])
    counter = array("i", [0])
    update({"values": values, "counter": counter})
    update(SimpleNamespace(values=values, counter=counter))
    assert list(values) == [4] and list(counter) == [2]
    for invalid in (memoryview(bytes(4)).cast("i"), array("d", [0]), [0]):
        try:
            update({"values": values, "counter": invalid})
        except TypeError as error:
            assert "counter" in str(error) and "buffer of i32" in str(error), error
        else:
            raise AssertionError("expected invalid second field to fail")
        values.append(0)  # The first export was released on partial failure.
        values.pop()
    assert list(values) == [4] and list(counter) == [2]
    # A writable field takes a C-contiguous buffer of any shape, first element first.
    grid = array("f", [10, 20, 30, 40])
    update({"values": memoryview(grid).cast("B").cast("f", (2, 2)), "counter": counter})
    assert list(grid) == [11, 20, 30, 40] and list(counter) == [3]
    try:
        update({"values": memoryview(grid)[::2], "counter": counter})
    except TypeError as error:
        assert "values" in str(error) and "C-contiguous buffer of f32" in str(error), error
    else:
        raise AssertionError("strided writable buffer accepted")
    counter.append(0)  # Successful calls released their exports too.


if __name__ == "__main__":
    main()
