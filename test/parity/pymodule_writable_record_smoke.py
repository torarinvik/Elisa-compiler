"""Run against a compiled pymodule_writable_record fixture on PYTHONPATH."""
from array import array
from types import SimpleNamespace

from writable_record import update


def main():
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
