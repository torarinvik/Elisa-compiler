"""Run against a compiled pymodule_writable_record fixture on PYTHONPATH."""
from array import array
from types import SimpleNamespace

from writable_record import transfer, update


def check_large_records():
    data = array("f", range(200))
    view = memoryview(data)
    # Shared reads, touching writes and zero-length slices are legal.
    records = [dict(source=view[:8], target=view[i:i + 2]) for i in range(8, 168, 2)]
    records.append(dict(source=view[9:9], target=view[:0]))
    assert transfer(records, []) == transfer(records[:40], records[40:]) == 81
    for field, overlap in (("target", view[9:11]), ("source", view[9:11]),
                           ("target", view[7:8]), ("target", view[8:10])):
        invalid = records[:-1] + [dict(records[-1], **{field: overlap})]
        for first, second in ((invalid, []), (invalid[:40], invalid[40:])):
            try:
                transfer(first, second)
            except ValueError as error:
                assert "shares memory" in str(error), error
            else:
                raise AssertionError("overlapping borrow accepted")


def main():
    check_large_records()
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
    counter.append(0)  # Successful calls released their exports too.


if __name__ == "__main__":
    main()
