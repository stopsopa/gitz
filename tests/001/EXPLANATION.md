# Test 001: gitz about itself, and what needs the key

No encryption happens here. The test checks the outer shell of the program:

- `gitz --version`, `gitz --help` (the commands and the table of env vars: default / defined
  in this shell / used by gitz), no arguments (help, exit code 1), an unknown command,
  a directory which is not a git repository
- the rule of the plan: **without `GITZ_SSH_KEY` every command fails, except `gitz init`,
  `gitz verify`, `--help`, `--version`**. So `init` and `verify` are expected to work,
  `add`, `rekey` and `status` to fail with a message which names the variable, and a failed
  `add` must leave the list in `gitz.sh` as it was
- wrong values of `GITZ_SSH_KEY`: a file which doesn't exist, the private key instead of the
  public one
- the key defined but **not loaded in the ssh-agent**: `gitz add` fails and prints the exact
  `ssh-add` command to run
