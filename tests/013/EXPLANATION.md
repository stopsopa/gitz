# Test 013: the env file `.git/.env`, and `gitz --env`

gitz looks for a file with env vars in the repository it is run in: `.git/.env` first. What
that file defines **wins over the shell**. The test exports `GITZ_EVENT_ADD` in the shell
(like a line of `~/.zshrc`, valid for every repository) and then writes `tmp/a/.git/.env`
(valid for that one clone).

- **no env file**: nothing is said, gitz carries on with what the shell defines
- **`.git/.env` with `GITZ_EVENT_ADD`**: `gitz add` starts with the line
  `<path>/.git/.env found and imported: GITZ_EVENT_ADD` and runs the command of the file, not
  the one of the shell. Lines of the file which are not variables of gitz are ignored
- from a subdirectory the file of the repository is still found, and the event runs in the
  directory `gitz add` was run in
- **`gitz --env`**: stdout has only `NAME=value` lines (with `export` in front for
  `gitz --env export`), the values gitz really uses, ready for `eval`; which file they came
  from is on stderr
- `gitz --help` shows `shell`, `.git/.env` and `used by gitz` for that variable (and the
  line `.git/.env` for every other variable too, empty when the file doesn't define it;
  without an env file no variable has such a line); `gitz status`
  and `gitz verify` start with the line about the env file; `gitz --version` stays one line
- **both `.git/.env` and `.env` exist**: `.git/.env` is the first one, nothing is taken from
  `.env`
- **an empty value** (`GITZ_EVENT_ADD=`) switches the event of the shell off in this
  repository
- **`GITZ_SSH_KEY` in `.git/.env`** (another key than the shell names): `gitz add` uses it,
  and so do the filter and the hook which git starts itself on `git add` and `git commit`
