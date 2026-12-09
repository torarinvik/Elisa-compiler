"""Read the libraries a Mach-O image loads and the run paths it searches, from its load commands.

This is what `otool -l` prints for those commands, read straight from the file, so a caller that
inspects many images does not start a process for each. A universal file holds one image per
architecture; the result covers all of them, each name once, in the order first seen.
"""

from __future__ import annotations

import mmap
import struct

# The first four bytes of a thin image: 32 or 64 bit, either byte order.
THIN_MAGICS = {
    b"\xfe\xed\xfa\xce": (">", 28), b"\xce\xfa\xed\xfe": ("<", 28),
    b"\xfe\xed\xfa\xcf": (">", 32), b"\xcf\xfa\xed\xfe": ("<", 32),
}
# The first four bytes of a universal file (always big-endian), and the size of each entry in
# its architecture table: fat_arch, or fat_arch_64.
UNIVERSAL_MAGICS = {b"\xca\xfe\xba\xbe": 20, b"\xca\xfe\xba\xbf": 32}
# Set on a load command the loader must understand.
REQUIRED_BY_LOADER = 0x80000000
LIBRARY_COMMANDS = {
    0xC,                              # LC_LOAD_DYLIB
    0x18 | REQUIRED_BY_LOADER,        # LC_LOAD_WEAK_DYLIB
    0x1F | REQUIRED_BY_LOADER,        # LC_REEXPORT_DYLIB
    0x20,                             # LC_LAZY_LOAD_DYLIB
    0x23 | REQUIRED_BY_LOADER,        # LC_LOAD_UPWARD_DYLIB
}
RUN_PATH_COMMAND = 0x1C | REQUIRED_BY_LOADER  # LC_RPATH


class MachOError(ValueError):
    """The file says it is a Mach-O image but its load commands cannot be read."""


def is_macho(first_bytes: bytes) -> bool:
    """Whether a file starting with these four bytes is a thin or universal Mach-O file."""
    return first_bytes in THIN_MAGICS or first_bytes in UNIVERSAL_MAGICS


def image_offsets(data) -> list[int]:
    """Where each thin image of the file starts."""
    magic = data[:4]
    if magic in THIN_MAGICS:
        return [0]
    entry_size = UNIVERSAL_MAGICS.get(magic)
    if entry_size is None:
        raise MachOError("not a Mach-O file")
    (count,) = struct.unpack_from(">I", data, 4)
    if 8 + count * entry_size > len(data):
        raise MachOError("architecture table runs past the end of the file")
    return [
        struct.unpack_from(">Q" if entry_size == 32 else ">I", data, 8 + each * entry_size + 8)[0]
        for each in range(count)
    ]


def command_string(data, command_start: int, command_size: int, order: str) -> str:
    """The string a load command names through its offset field (lc_str)."""
    (offset,) = struct.unpack_from(order + "I", data, command_start + 8)
    if not 12 <= offset < command_size:
        raise MachOError("load command string lies outside its command")
    text = data[command_start + offset:command_start + command_size]
    return text.split(b"\0", 1)[0].decode("utf-8", "surrogateescape")


def image_commands(data, start: int) -> tuple[list[str], list[str]]:
    """The run paths and loaded libraries of the thin image at START, in command order."""
    layout = THIN_MAGICS.get(data[start:start + 4])
    if layout is None:
        raise MachOError(f"no Mach-O image at offset {start}")
    order, header_size = layout
    command_count, commands_size = struct.unpack_from(order + "II", data, start + 16)
    end = start + header_size + commands_size
    if end > len(data):
        raise MachOError("load commands run past the end of the file")
    run_paths: list[str] = []
    libraries: list[str] = []
    position = start + header_size
    for _ in range(command_count):
        command, command_size = struct.unpack_from(order + "II", data, position)
        if command_size < 8 or position + command_size > end:
            raise MachOError("a load command runs past the load commands")
        if command == RUN_PATH_COMMAND:
            run_paths.append(command_string(data, position, command_size, order))
        elif command in LIBRARY_COMMANDS:
            libraries.append(command_string(data, position, command_size, order))
        position += command_size
    return run_paths, libraries


def load_commands(path: str) -> tuple[list[str], list[str]]:
    """The run paths and loaded libraries of every image in the file at PATH, each once."""
    # Mapped, so only the pages holding the headers are read.
    with open(path, "rb") as source, mmap.mmap(source.fileno(), 0, access=mmap.ACCESS_READ) as data:
        try:
            per_image = [image_commands(data, start) for start in image_offsets(data)]
        except struct.error as error:
            raise MachOError(f"truncated Mach-O file: {error}") from error
    unique = lambda lists: list(dict.fromkeys(name for names in lists for name in names))
    return unique(run_paths for run_paths, _ in per_image), unique(libraries for _, libraries in per_image)
