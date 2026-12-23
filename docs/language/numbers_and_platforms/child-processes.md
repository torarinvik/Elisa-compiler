# Running other programs: `ChildProcesses`

`std:elisacore_processes.elisa` starts other programs, waits for them and stops them, with one
interface for macOS, Linux, FreeBSD and Windows. `std:elisacore_program.elisa` tells a program
about itself: its arguments, its own path, its number and the folder for temporary files.

- `ChildProcesses::group()` opens a `ChildGroup`, and `close` consumes it.
- `ChildProcesses::start(&group, &command)` starts a program. A `ProcessCommand` holds the
  arguments, of which the first names the program, the variables to change in its
  environment, files for its output and errors, or an empty name for this program's own, and
  how it meets requests to stop. A program that does not exist raises `ProcessError.NotFound`.
- `ChildProcesses::first_ended(children, milliseconds)` waits until one of several children
  has ended, and tells which and how: `Exited(status)` or `Signalled(signal)`.
- `ChildProcesses::answer(&command, milliseconds)` runs a program to its end and gives its
  `ProgramAnswer`: how it ended, and the bytes that it wrote as output and as errors. It
  stops a program that takes longer and raises `ProcessError.TooLong`.
- `ChildProcesses::start_with(&group, &command, &files)` starts a program with files that this
  one has open. `ChildFiles` holds the descriptors that take its output and errors, or null,
  and those that stay open in it. `PosixFile::descriptor` tells a stream's descriptor.
- `ChildProcesses::stop(children, milliseconds)` asks the children to stop, and ends those that
  have not in that time.
- `StopRequests::held()` keeps Ctrl-C and requests to terminate from ending this program, which
  then finds them with `StopRequests::asked()` and can wind up first.
- `Program::own_path()` gives the path of the program's own file. On Linux without `/proc`, as in
  some containers and build sandboxes, it follows the path or the name that the program was
  started by, so call it before the program leaves the folder it was started in.
- `Program::arguments(argc, argv)` gives the arguments in UTF-8. On Windows `main` itself
  receives them without the letters that the system's code page lacks.

## What differs between systems

- When a program on Windows dies, its groups' children end with it, by a job object. POSIX has
  no such means that every system shares: a child that must not outlive its parent asks
  `ChildProcesses::parent_left(number)` now and then.
- A program on POSIX inherits every open file of this one that is not withheld from it
  (`PosixFile::withhold`), and one that it is given under the same number. A lock on such a file
  lasts until both have let go of it, so a program can hold a lock that its parent took. On
  Windows a program inherits only what it is given, does not learn the number, and a lock
  stays with the process that took it.
- A Windows program cannot be asked to stop, so `stop` ends it at once.
- Windows passes a program one line of text. The library quotes the arguments so that the C
  runtime and `CommandLineToArgvW` split the line into the same ones. Batch files, whose
  arguments `cmd.exe` reads by other rules, are refused: name `cmd` and `/c` to run one.
- Paths on Windows may be up to 260 units long, unless the system and the program allow more.
- The tests run on macOS and Linux. For FreeBSD and Windows they only compile the code.
