# TCP connections: `Tcp`

`std:tcp.elisa` listens for and makes TCP connections over IPv4 and reads and writes them
as streams of bytes. Every call blocks until it is done. An address is its four bytes in
the order they are written: `[127, 0, 0, 1]` is this machine alone, and `[0, 0, 0, 0]`,
for a listener, every interface the machine has.

```elisa
include "std:elisacore_runtime_prelude.elisa"
include "std:tcp.elisa"

# Send back the first bytes of the next connection to `port` of this machine.
def echoed_once(port: u16) -> void error[TcpError] can[Blocking.IO, Abort.Panic]:
    listener: TcpListener = try Tcp::listening([127, 0, 0, 1], port)
    connection: TcpConnection = try Tcp::accepted(&listener)
    buffer: mutable u8[1024] = []
    count: usize = try Tcp::received(&connection, buffer[0:1024])
    try Tcp::sent(&connection, buffer[0:count])
    _ = Tcp::closed(connection) and Tcp::stopped(listener)
```

- `Tcp::listening(address, port, waiting = 16)` listens; port nought asks the system for a
  free port, which `Tcp::port(&listener)` reports. `Tcp::accepted(&listener)` waits for
  the next connection and `Tcp::connected(address, port)` makes one. Each raises
  `TcpError.Refused` when the system will not have it.
- `Tcp::received(&connection, buffer)` waits for bytes, reads them into the start of
  `buffer` and returns how many, at least one. `Tcp::filled` reads until the buffer is
  full and `Tcp::sent` writes every byte. Each raises `TcpError.Closed` when the other
  end has closed the connection or it has failed; a write to a closed connection is an
  error and never the signal that would end the program.
- `Tcp::waiting(&connection, milliseconds)` lets a read wait that long for bytes before
  it raises `TcpError.Quiet`; nought, as a new connection has it, waits for ever.
- `Tcp::closed(connection)` and `Tcp::stopped(listener)` give them back and return false
  when the system refused.

A connection sends small writes at once instead of gathering them. The module exists on
macOS, Linux and FreeBSD; Windows and WebAssembly targets have no definition of it.
`std:sha1.elisa` (`Sha1::digest`) and `std:base64.elisa` (`Base64::encoded`,
`Base64::decoded`) hold what the opening handshake of a WebSocket needs beside it.

## Waiting for either of two inputs

`try Tcp::readable_pair(first, second, milliseconds)` borrows two distinct
open socket descriptors and returns a `u8` mask without consuming data.
Bit 0 identifies the first descriptor and bit 1 the second. Both bits
can be set. Zero indicates a timeout. Pass zero milliseconds to check
immediately. A hangup or socket error also wakes the reader, so handle
closure on the subsequent read. Keep both descriptors open throughout
the wait and avoid competing readers.

Negative descriptors, repeated descriptors and negative timeouts raise
`TcpError.Refused`. An invalid open-file reference or a failed system
wait, including interruption, raises `TcpError.Closed`.
