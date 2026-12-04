# Test 012: the example command `shell/GITZ_EVENT_ADD.sh`

The script is an example of what `GITZ_EVENT_ADD` is for: it writes every path which
`gitz add` just added to the ignore files of other tools (`.prettierignore`, `.npmignore`,
`.dockerignore`, `.eslintignore`), so a secret is also skipped by a formatter, a package, an
image.

The script has two lists, each with a default and each can be given from outside as a list
separated with `:`: `GITZ_IGNORE_FILES` (the files to write to) and `GITZ_EXTENSIONS` (only
added files which end with one of these are written). The first part of the test gives both
(four ignore files, every extension).

First **by hand**, with paths on its stdin and three prepared files:

- its output: one line for each file of `IGNORE_FILES` (found, with or without a `# gitz`
  section; or not found, skipped), then one line `<file> ADD <path>` for each addition
- **where a path goes**: always between the two `# gitz` lines. A file which has none
  gets the two lines at its end, once, with the first path added to it (also when that file
  has no new line at its end, or is empty)
- a path which is already in the file (anywhere) is not added; `./` at the beginning of a
  path is removed; a path with spaces stays one line
- a file which doesn't exist is never created
- the same paths again: nothing is added, the files are not touched
- **one `# gitz` line, or three**: a clear error, exit code 1, before anything is changed in
  any file
- no ignore file at all: nothing to do, exit code 0

- **the defaults** (nothing given from outside): only `.prettierignore`, only `.json`,
  `.ts`, `.js`, `.tsx`, `.jsx`. Every other added file gets a line `SKIP <path> ...` and is
  written nowhere
- **both lists from outside**: another file, other extensions; an empty element of a list is
  not an element; an extension in upper case is another extension
- **`GITZ_IGNORE_FILES` empty** (or only separators): a clear message, exit code 0, nothing
  is written

Then **through gitz** (`GITZ_EVENT_ADD="/bin/bash shell/GITZ_EVENT_ADD.sh"`):

- `gitz add` of a file and of a directory, in the root of the repository: the paths arrive
  as `gitz.sh` has them and are written to the ignore files which exist there
- `gitz add` from a subdirectory: the script runs in that directory and looks for the
  ignore files there, as they are written in `IGNORE_FILES` (relative paths). It finds none
  and creates none: run `gitz add` where the ignore files are, or put a `cd` into the script
- the two lists written to **`.git/.env`** of the repository: they win over the shell and
  reach the script (gitz takes every `GITZ_*` variable of the env file, also the ones it
  doesn't read itself), and `gitz --env` lists them
- a broken ignore file: the script ends with 1, so `gitz add` ends with 1; the file is still
  on the list
