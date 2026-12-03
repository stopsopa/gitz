# Test 001: gitz about itself, and what needs the key

No encryption happens here. The test checks the outer shell of the program:

- `gitz --version`, `gitz --help` (the commands, and one block for each env var: its
  description, then `default` / `shell` / `used by gitz` with the values between `>` and
  `<`; no table, no line longer than 100 characters), no arguments (help, exit code 1), an unknown command,
  a directory which is not a git repository
- the rule of the plan: **without `GITZ_SSH_KEY` every command fails, except `gitz init`,
  `gitz verify`, `--help`, `--version`**. So `init` and `verify` are expected to work,
  `add`, `rekey` and `status` to fail with a message which names the variable, and a failed
  `add` must leave the list in `gitz.sh` as it was
- wrong values of `GITZ_SSH_KEY`: a file which doesn't exist, a file which is not a key
- the **three ways to name the key**: the path of the private key file, of the public key
  file, or the fingerprint. All give the same key. A private key file without a `.pub` next
  to it works too, also one with a passphrase: only the part of the file which is not
  encrypted is read. The file only names the key: with the key out of the agent git is
  stopped even though the private key file is right there
- the key defined but **not loaded in the ssh-agent**: `gitz add` fails and prints the exact
  `ssh-add` command to run
