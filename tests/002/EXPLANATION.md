# Test 002: the main path, one repository and its remote

Two real git repositories in `tmp/`: `a` (a working directory) and `remote.git` (bare, the
remote `origin` of `a`). The key `key1` is loaded in the private ssh-agent of the test.

What is done: `gitz init`, `gitz add` (a file, a whole directory, a path with spaces),
`git add`, `git commit`, `git push`. `gitz add` changes only `gitz.sh` and stages nothing
(checked); the files are encrypted when `git add` stages them. Then **both sides are inspected**:

- local working directory: every file plain, the binary file byte for byte as before
- what git stores (staged, `HEAD`, and `main` of the remote): listed text files start with
  `#ssenc1 lines`, the binary one with `#ssenc1 blob`, everything else (also `gitz.sh`) is
  plain; no plain line of `.env` exists on the remote; the key line names `key1`

Also checked:

- the list holds one line for each file (a directory is expanded), ignored files are skipped
- `gitz add` refuses an ignored file, a missing one, one outside of the repository, `gitz.sh`
- `gitz init` twice changes nothing
- **an edit of one line changes exactly one line of the stored file**, the other lines stay
  byte for byte the same; `git diff` shows plain text
- files which were only touched are not modified for git (encrypting the same content gives
  the same stored file)
- `gitz status` reports everything fine, and the `ssh-keygen ... | cut ...` line it prints at
  the end really prints the fingerprint shown next to the files
- `gitz status` shows **how the clone is connected with git, as it is on the disk**: which
  `gitz` git starts, every setting in `.git/config` with its value, the lines of
  `.git/info/attributes`, the hooks, and what `git check-attr` answers for every listed file.
  A setting changed by hand and a removed one are named with the expected value; `gitz init`
  repairs them
- `gitz status` has one line about **the next restart** (will the key be in the ssh-agent
  again). What it says depends on the machine, so the test checks only that the line is
  there, that it doesn't change the exit code, and that `GITZ_CHECK_RESTART=false` (which
  every other test uses) removes it
