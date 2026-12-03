# Test 011: the event `GITZ_EVENT_ADD`

`GITZ_EVENT_ADD` holds a command line of the user (`/bin/bash path/to/script.sh`). gitz runs
it after `gitz add` put new files on the list and staged them. The test uses a script
(`tmp/event.sh`) which prints what it was given: its arguments, every line of its stdin, the
event, whether it runs in the root of the repository, and two lines on stderr.

Checked:

- **the frame**: `==== GITZ_EVENT_ADD="<the value>" === start ===`, the lines of the command
  marked `stdout: ` / `stderr: `, then `... === end ===`. The frame is the last thing
  `gitz add` prints, and all of it (also the stderr of the command) is on the stdout of gitz
- **the paths come on stdin**, one line for each file which was added, relative to the root
  of the repository, also when `gitz add` is called from a subdirectory with a directory and
  a path with spaces. The command gets no arguments from gitz
- **when it is not run**: nothing new was added; `gitz add` failed. With a listed file and a
  new one only the new one is on stdin. Also an add which gets as far as writing the list
  and then can't stage: the list is put back, the command is not run
- **the exit code**: the command ends with 7, `gitz add` ends with 7 and says so on stderr;
  the file stays on the list and staged encrypted (the event runs after the work, nothing is
  taken back)
- **the value is a command line**: quotes around a script path with spaces work, and the
  arguments written in the value are the only arguments of the command
- **many files**: 3000 added files arrive as 3000 lines (arguments would run into the size
  limit of the operating system sooner or later, stdin has none); a command which doesn't
  read its stdin at all works too
- a command which doesn't exist: exit code 127 of the shell, its message inside the frame
- the variable not defined: no frame, nothing is run
