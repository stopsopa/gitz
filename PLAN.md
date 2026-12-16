# gitz: plan

Selected files of a git repository stay plain in the working directory and are stored
encrypted in git (local `.git` and the remote). The key comes from the ssh-agent.

Read first: `__linked/STOPSOPA__gits` (`src`, `tests`, `examples`, `*.md`, `gits --help`) and
`__linked/STOPSOPA__xx` (release, `--update`, README). Reuse ideas, build something different.

## 1. How it works

Hooks can't do it: a push sends commits as they are, and there is no hook before a pull.
The mechanism is git's **filters**; hooks are only guards.

| Piece | Runs | Does |
|---|---|---|
| clean filter | `git add` | plain file -> encrypted blob |
| smudge filter | checkout, pull, clone | encrypted blob -> plain file |
| diff textconv | `git diff`, `git log -p` | shows plain text |
| merge driver | merge | decrypt 3 versions, merge, encrypt (no conflicts in ciphertext) |
| hooks `pre-commit`, `pre-push` | commit, push | block, see [5](#5-guards) |
| hooks `post-checkout`, `post-merge` | checkout, pull | refresh the mapping, say what was decrypted |

Encryption: `ssenc1` of [stopsopa/encrypt](https://github.com/stopsopa/encrypt), compiled into
the binary (like `gits_combined`): text files line by line, binary files as blob, detected
automatically. The clean filter gives the stored version as `previous`, so only edited lines
change. Encrypted files are recognized by their header (`#ssenc1` + `#slot`), no key needed.

## 2. Config

`gitz.sh` in the root of the repository, committed. A list of files:

```bash
#!/bin/bash

GITZ_LIST=(
    ".env"
    "secrets/token.txt"
    "secrets/cert.bin"
    # comment between elements
    "config/with space.json"
)
```

- paths relative to the root of the repository
- **only files, never a directory**: the list says exactly what is encrypted. A file created
  later next to a listed one is not encrypted until it is added
- committed, so every clone has the same list. `gitz.sh` itself can't be on the list
- no config: gitz does nothing, git works as normal
- `gitz init` writes `* filter=gitz` into `.git/info/attributes`: **every file of the repository
  goes through gitz, which reads `gitz.sh` each time** (listed: encrypt, the rest: passed
  unchanged). Nothing generated from the list can get out of date
- `diff=gitz merge=gitz` for each listed file: a generated block there, refreshed by every gitz
  command and hook (out of date = a diff shown encrypted, never a file stored plain)

## 3. Environment variables

| Variable | |
|---|---|
| `GITZ_SSH_KEY` | which key of the ssh-agent: path of its private key file, of its public key file, or its `SHA256:...` fingerprint. It only names the key, the agent signs. `ssh-ed25519` or `ssh-rsa` |
| `SSH_AUTH_SOCK` | the agent |

- not defined: every command fails, except `gitz init`, `gitz verify`, `--help`, `--version`
- key not loaded in the agent: clear message with the `ssh-add` to run
- `--help` shows a block for each: default / defined in the shell / used by gitz (not a table: unreadable in a terminal)

## 4. Commands

Everything is per repository, there is no machine-wide step.

| Command | Does |
|---|---|
| `gitz init` | once in every clone. No `gitz.sh`: creates it from the template (downloaded from GitHub, this repository). Writes the filter, diff and merge definitions into `.git/config`; installs the hooks (existing hooks are kept and chained). In a clone which came with `gitz.sh`: decrypts the listed files |
| `gitz add <file or directory>...` | adds to the list in `gitz.sh`. Only `gitz.sh` is changed, nothing is staged: staging is the decision of the user (git encrypts a listed file when it is staged). A directory: every file found below it is added as its own line (files ignored by git and symbolic links are skipped). Says what was added. Warns when a file is already in the history plain |
| `gitz remove <path>...` | the opposite: only `gitz.sh` is changed, nothing is staged; staged afterwards the file is stored plain |
| `gitz status` | first the health lines (config, key in the agent, filters, hooks), then every listed file: stored encrypted or plain (last commit, remote) and with which key (fingerprint). At the end it prints, ready to copy, the command which gives the fingerprint of the key in use, to compare with the list: `ssh-keygen -lf "${GITZ_SSH_KEY}" \| cut -d " " -f 2` (with the real path; `GITZ_SSH_KEY` is a fingerprint: `ssh-add -l`). Exit 1 when something is wrong |
| `gitz verify [<commits>]` | exit 1 when a listed file is stored plain in the given commits (default: the last one). Needs no key: an encrypted file is recognized by its header. The hooks use it; meant also for CI |
| `gitz rekey <new key>` | every listed file encrypted again for the new key (new data key; `--rewrap-only`: only the `#slot` lines). Then commit, push, change `GITZ_SSH_KEY` |
| `gitz --help`, `--version`, `--update` | `--update` like `__linked/STOPSOPA__xx/UPDATE_IMPLEMENTATION.md` |

Called by git, not by the user: `gitz clean`, `smudge`, `textconv`, `merge`, `hook <name>`.

Every day is plain git: `git add`, `commit`, `push`, `pull`.

## 5. Guards

Goal: **a listed file never gets into git plain.** Everything which connects gitz with git is
used for it. Three levels:

- **filters**: inside git, `required`, no flag of git skips them
- **hooks**: `pre-commit`, `pre-push`; they look at the content which is really stored
- **CI**: `gitz verify` on the remote side, for what no local check can see

| How a plain file could get in | Stopped by |
|---|---|
| no `GITZ_SSH_KEY`, key not in the agent | filter: `git add` / `commit -a` of a listed file fail (clean), `pull` / `checkout` / `merge` fail when they write an encrypted file (smudge). A file which is not listed needs no key |
| broken `gitz.sh`, no binary | filter: fails for every file |
| `gitz.sh` edited by hand, or changed by a pull | filter: it reads the list on every run |
| a file stored encrypted is no longer on the list (line deleted, file renamed or moved) | filter: clean refuses a file which is not listed while its stored version is encrypted. Only `gitz remove` allows it. Hook: a listed path which is missing in the commit blocks it |
| listed, but stored plain (staged before it was listed, filter bypassed by plumbing or `git -c`) | hooks: every listed file in what is committed / pushed must be encrypted |
| `git commit --no-verify`, `git push --no-verify` (hooks skipped) | filters still run; CI |
| a clone where `gitz init` was not run: no filters, no hooks | nothing local can. CI; and in every other clone the next pull says loudly which listed file came plain |
| a new file next to listed ones | can't be known: `pre-commit` only warns |
| the file is plain in older commits | `gitz add` warns: the secret in it has to be changed |

- `git push` has no filter (it sends commits as they are): there `pre-push` is the guard, and
  the clean filter before it, which lets no plain listed file into a commit
- `gitz init` stops when the repository uses another filter (e.g. git-lfs): `* filter=gitz`
  would turn it off
- the hooks print which files go encrypted; `post-merge` / `post-checkout` which were decrypted
- a clone without `gitz init`: the listed files are ciphertext in the working directory;
  `gitz status` says to run `gitz init`

## 6. Tests, example, release

- **tests** (skill `bash-tests`): real repositories, one local and one as its remote, created in
  the test directory. After push and after pull the files are inspected on both sides (plain
  here, encrypted there). Also: binary file, edit of one line changes one line, missing key,
  rekey, and every row of the table in [5](#5-guards)
- **example/** like `__linked/STOPSOPA__gits/examples`: `SUMMARY.md` (the main paths, to repeat
  by hand) and `auto.sh` like `examples/encrypt_os_ssh_agent/auto.sh` (the same paths as one
  script, a label around every step, `bash-tests` tools inside). Its scenario:
  1. generate keys, `gitz init`, `gitz add`
  2. key not in the agent: `git push` stops with a clear message
  3. `ssh-add`, push, the remote has the files encrypted
  4. clone, `gitz init`, the files are plain
  5. rekey: `gitz status` before and after; the fingerprints it shows are compared with the
     result of the `ssh-keygen -lf ... | cut -d " " -f 2` line it printed
- **release**: `tag.sh` + GitHub action on a new tag, like `__linked/STOPSOPA__xx/tag.sh` and
  `__linked/STOPSOPA__gits/tag.sh` (skill `xx`). The release page has the checksum commands ready
  to copy. Installation in `README.md` like in both projects

## 7. To confirm

1. subcommands (`gitz init`, `gitz add`) instead of flags (`gitz --init`, `gitz --add`); flags
   only for `--help`, `--version`, `--update`
2. everything per repository in `gitz init` (no `gitz --hooks`, nothing global in
   `~/.gitconfig`). Why: git silently ignores a filter which is not defined, a lost global config
   would store listed files plain
3. `gitz add` creates `gitz.sh` and does what `gitz init` does when it was not run yet
4. Rust, one binary with the encryption compiled in
5. `* filter=gitz` for the whole repository (strongest: the list can't get out of date; price:
   every file passes through gitz, no other filter like git-lfs in that repository) instead of
   a generated line for each listed file
6. `gitz verify` + an example of a GitHub action which runs it

## 8. Order of work

1. skeleton: config, env vars, `--help`, `--version`
2. clean / smudge + `init` + `add`, tests with a remote
3. textconv, merge driver, hooks, `verify`
4. `status`, `remove`, `rekey`
5. `example/`, `auto.sh`
6. release, `--update`, `README.md`
