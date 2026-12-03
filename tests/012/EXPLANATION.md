# Test 012: the example command `shell/GITZ_EVENT_ADD.sh`

The script is an example of what `GITZ_EVENT_ADD` is for: it writes every path which
`gitz add` just added to the ignore files of other tools (`.prettierignore`, `.npmignore`,
`.dockerignore`, `.eslintignore`), so a secret is also skipped by a formatter, a package, an
image.

First **by hand**, with paths on its stdin and three prepared files:

- its output: one line for each file of `IGNORE_FILES` (found, with or without a `# gitz`
  section; or not found, skipped), then one line `<file> ADD <path>` for each addition
- **where a path goes**: between the two `# gitz` lines of a file which has them, at the end
  of a file which has none (also when that file has no new line at its end, or is empty)
- a path which is already in the file (anywhere) is not added; `./` at the beginning of a
  path is removed; a path with spaces stays one line
- a file which doesn't exist is never created
- the same paths again: nothing is added, the files are not touched
- **one `# gitz` line, or three**: a clear error, exit code 1, before anything is changed in
  any file
- no ignore file at all: nothing to do, exit code 0

Then **through gitz** (`GITZ_EVENT_ADD="/bin/bash shell/GITZ_EVENT_ADD.sh"`):

- `gitz add` of a file and of a directory, in the root of the repository: the paths arrive
  as `gitz.sh` has them and are written to the ignore files which exist there
- `gitz add` from a subdirectory: the script runs in that directory and looks for the
  ignore files there, as they are written in `IGNORE_FILES` (relative paths). It finds none
  and creates none: run `gitz add` where the ignore files are, or put a `cd` into the script
- a broken ignore file: the script ends with 1, so `gitz add` ends with 1; the file is still
  added and staged encrypted
