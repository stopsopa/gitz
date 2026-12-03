# Test 014: the env file `.env`

When a repository has no `.git/.env`, gitz reads `.env` in its root. The test exports
`GITZ_EVENT_ADD` in the shell and writes `tmp/a/.env`.

- **`.env` with `GITZ_EVENT_ADD` among other things** (the `.env` of a project is normally
  about the project): `gitz add` starts with `<path>/.env found and imported:
  GITZ_EVENT_ADD` and runs the command of the file; from a subdirectory the `.env` of the
  root is the one
- `gitz --env` lists only the variables of gitz, nothing else of that file
- `gitz --help` has for every variable a line named `.env` between `shell` and
  `used by gitz`
- **the format**: values in double or single quotes, a comment after a value without
  quotes, and nothing is expanded (`${NOT_EXPANDED}` stays as it is): gitz reads the file,
  no shell does
- **a `.env` with nothing of gitz in it**: no line at the commands, the shell is used;
  `gitz --env` still says on stderr that the file was found
- **a `.env` which git tracks is not read**, and that is said. A file which comes with a
  clone must not be able to define a command (`GITZ_EVENT_ADD`) which gitz then runs on this
  machine. The same lines in `.git/.env`, which is never cloned, are used
- **outside of a repository**: the `.env` of the current directory is read
