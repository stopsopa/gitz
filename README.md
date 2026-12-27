# gitz

## Why this project exists

I wanted a few files of a repository (`.env`, tokens) to be encrypted on the remote and
plain on my disk. The established way is [git-crypt](https://github.com/AGWA/git-crypt) with
GPG, and I gave it an honest try. It is solid, well-proven software. It was just more than I
wanted to carry for this one job:

- **a second key system next to the one I already use.** GPG brings its own agent, a program
  to ask for the passphrase, a keyring, a trust database and revocation certificates, each
  with something to configure and to back up. I already have ssh keys and an ssh-agent
  running in every terminal
- **no command to change the key.** Replacing a key which may have leaked is a procedure done
  by hand
- **a whole file is encrypted at once.** One edited line changes the entire stored file, and a
  merge conflict is a conflict of the whole file

So gitz does the same job with what is already there: the key is an ssh key in the
ssh-agent, the setup is one command in a clone (`gitz init`), changing the key is one command
(`gitz rekey`), and text files are encrypted line by line, so diffs and merges keep working.

The encryption itself is not written here. It comes from my other project,
[stopsopa/encrypt](https://github.com/stopsopa/encrypt): a small library and command line
tool (`ssenc`) for exactly this kind of encryption, line by line with a key from the
ssh-agent. gitz compiles that library in and adds the git side around it.

## What it does

Selected files of a git repository (`.env`, tokens, certificates) stay **plain in the working
directory** and are stored **encrypted in git**: in `.git` and on the remote. The key comes
from the ssh-agent which is already running in your terminal.

After a one-time setup everything is plain git: `git add`, `git commit`, `git push`, `git pull`.

**Encryption:** format `ssenc1` of [stopsopa/encrypt](https://github.com/stopsopa/encrypt)
([the specification](https://github.com/stopsopa/encrypt/blob/main/SPEC.md)), compiled into the
binary. AES-256-CTR + HMAC-SHA-256 in a SIV construction (authenticated, deterministic). Text
files are encrypted **line by line**: an edit changes only the edited lines of the stored
file. Binary files are stored as a blob. The key of a file is wrapped with a signature made by
the ssh-agent (`ssh-ed25519` or `ssh-rsa`), the private key never leaves the agent.

Every step of this page can be tried by hand in a throwaway directory:
[example/SUMMARY.md](example/SUMMARY.md), or watched as one script: `/bin/bash example/auto.sh`.

1. [Install](#1-install)
2. [The first repository](#2-the-first-repository)
3. [Every day](#3-every-day)
4. [Another clone](#4-another-clone)
5. [The list: gitz.sh](#5-the-list-gitzsh)
6. [Is it really encrypted: status, verify](#6-is-it-really-encrypted-status-verify)
7. [Another key: rekey](#7-another-key-rekey)
8. [What stops what](#8-what-stops-what)
9. Reference: [commands](#commands), [environment variables](#environment-variables), [env file of a repository](#env-file-of-a-repository-gitenv-env), [what gitz writes](#what-gitz-writes), [update](#update), [docker](#docker), [development](#development)
10. [GITZ_EVENT_ADD](#gitz_event_add): your own command after `gitz add`

## 1. Install

### Download and verify

Go to [GitHub Releases](https://github.com/stopsopa/gitz/releases), open the release you want
(the latest one normally) and run the block of your platform (`gitz-darwin-arm64`,
`gitz-linux-x64`, `gitz-linux-arm64`). It creates a new temporary directory, `cd`s into it,
downloads the binary there as `gitz` and verifies its checksum.

The verification has to end with `gitz: OK`. Then come back here, **in the same terminal**
(you are in the directory with the downloaded file).

Or build it instead: `/bin/bash compile.sh` gives `bin/<arch>/gitz`.

### Install

In the directory with the downloaded file:

```sh
mkdir -p ~/.gitz
mv gitz ~/.gitz/
chmod 755 ~/.gitz/gitz

# check that it runs: the help page
~/.gitz/gitz --help
```

git starts gitz by its name (the filter, the hooks), so it **has to be in PATH**. Run **one**
of the two blocks: the first is for zsh (`~/.zshrc`), the second for bash (`~/.bashrc`). It is
safe to run it again: when the lines are already there (the comment
`# gitz - https://github.com/stopsopa/gitz` is what is looked for), nothing is added:

```sh
if grep -qF '# gitz - https://github.com/stopsopa/gitz' ~/.zshrc 2> /dev/null; then
  echo "already in ~/.zshrc, nothing added"
else
  cat <<'EEE' >> ~/.zshrc

# gitz - https://github.com/stopsopa/gitz
export PATH="${HOME}/.gitz:${PATH}"
EEE
  echo "added to ~/.zshrc"
fi
```

```sh
if grep -qF '# gitz - https://github.com/stopsopa/gitz' ~/.bashrc 2> /dev/null; then
  echo "already in ~/.bashrc, nothing added"
else
  cat <<'EEE' >> ~/.bashrc

# gitz - https://github.com/stopsopa/gitz
export PATH="${HOME}/.gitz:${PATH}"
EEE
  echo "added to ~/.bashrc"
fi
```

Open a new terminal, then `gitz --version`.

### The key

`GITZ_SSH_KEY` names the key gitz encrypts with. Any of the three:

```sh
export GITZ_SSH_KEY="${HOME}/.ssh/gitz"          # the path of the private key file
export GITZ_SSH_KEY="${HOME}/.ssh/gitz.pub"      # the path of the public key file
export GITZ_SSH_KEY="SHA256:uy1Sqt1s..."         # the fingerprint (ssh-add -l)
```

Whichever form, it **only names the key: the key has to be loaded in the ssh-agent**
(`ssh-add`), the agent does the signing. A private key file is never used to sign and its
passphrase is never asked for: gitz reads only its public part (from the `.pub` next to it,
else from the header of the private key file, which is not encrypted).

A separate key only for gitz, next to the ones you already have:

```sh
ssh-keygen -t ed25519 -C "gitz" -f ~/.ssh/gitz      # creates ~/.ssh/gitz and ~/.ssh/gitz.pub
ssh-add ~/.ssh/gitz                                  # into the agent (again after every reboot,
                                                     # macOS: ssh-add --apple-use-keychain keeps it)
ssh-add -l                                           # expect: a line with the fingerprint of that key
```

The fingerprint, for the third form of `GITZ_SSH_KEY`: from the key file, or from the agent
(the second column of the line of that key):

```sh
ssh-keygen -lf ~/.ssh/gitz.pub | cut -d " " -f 2     # SHA256:uy1Sqt1sUxe+QkZye05sQOiGmtaf6rgvLf+t0fGALRk
ssh-add -l                                           # 256 SHA256:uy1Sqt1s... gitz (ED25519)

export GITZ_SSH_KEY="$(ssh-keygen -lf ~/.ssh/gitz.pub | cut -d " " -f 2)"
```

A fingerprint needs no key file on the machine at all, only the key in the agent (e.g. an
agent forwarded over ssh). `gitz status` prints the fingerprint of the key in use.

**After a restart** the ssh-agent is empty again and the key has to come back into it.
`gitz status` has a line about it, with the commands for your machine:

- **macOS**: store the passphrase of the key in the Keychain once, and let a startup file of
  your shell load the keys of the Keychain at every login:

  ```sh
  /usr/bin/ssh-add --apple-use-keychain ~/.ssh/gitz                       # once, asks for the passphrase
  echo '/usr/bin/ssh-add -q --apple-load-keychain' >> ~/.zprofile         # zsh (bash: ~/.bash_profile)
  ```

  `gitz status` says `ok` (green) or `no` (red) for "the passphrase of this key is in the
  Keychain". It finds out by loading the keys of the Keychain into a throwaway ssh-agent of
  its own; yours is not touched. `/usr/bin/ssh-add` is the one of macOS (another `ssh-add`
  doesn't know these options)
- **Linux**: there is no common place which records it, so `gitz status` says that it can't
  check (`??`). A line in `~/.profile` (`ssh-add -q ~/.ssh/gitz`, asks for the passphrase once
  per login), the program `keychain`, or the key wallet of the desktop (GNOME Keyring, KDE
  Wallet)

On both it also says whether a startup file of your shell runs `ssh-add` at all. This line
never changes the exit code of `gitz status`; `GITZ_CHECK_RESTART=false` switches it off.

**Back up `~/.ssh/gitz` (the private key).** Without it the encrypted files can't be read by
anybody, with it everybody can read them.

## 2. The first repository

In a git repository, once:

```sh
gitz init
```

It creates `gitz.sh` (the list, empty) and ties this clone to gitz, everything inside `.git`
([what gitz writes](#what-gitz-writes)). Then:

```sh
gitz add .env secrets/        # a file, a directory (every file below it): written to gitz.sh
git add gitz.sh .env secrets/ # your decision what is staged: git encrypts the listed files here
git commit -m "secrets"       # gitz: committed encrypted: .env, secrets/cert.bin, secrets/token.txt
git push                      # gitz: pushed encrypted: ...
```

**`gitz add` changes only `gitz.sh`. It stages nothing**: what goes into a commit, and when,
stays your decision, like with every other change in the repository. A listed file is
encrypted at the moment git stages it (`git add`, `git commit -a`), by the filter.

A file which git already tracks shows up in `git status` as modified right after `gitz add`
(its content is not touched, only its modification time: without that git would not look at
it again, and `git add` of it would do nothing). Staged, it is stored encrypted.

Nothing can slip through between the two steps: a commit which has the new `gitz.sh` but a
listed file still plain, or not at all, is stopped by the `pre-commit` hook.
Check both ends:

```sh
cat .env                                    # plain
git cat-file blob HEAD:.env                 # what git stores: #ssenc1 lines ..., #slot ..., one token for each line
git cat-file blob origin/main:.env          # the same on the remote
```

`gitz add` in a repository where `gitz init` was not run does the init first: one command is
enough.

A file which was already committed plain is encrypted from now on, but **its old versions stay
in the history**: `gitz add` warns, change the secrets which are in it.

## 3. Every day

Nothing of gitz:

```sh
git add . && git commit -m "..." && git push     # listed files are encrypted on the way into git
git pull                                         # and decrypted on the way out:  gitz: decrypted: .env
git diff, git log -p                             # show plain text
```

An edit of one line of a listed text file changes one line of the stored file. Merges work
on the plain text: conflict markers are around plain lines, the result is stored encrypted.

## 4. Another clone

`.git` is not cloned, so a fresh clone has the list (`gitz.sh`) but no filter: the listed
files are in the working directory as they are stored, encrypted.

```sh
git clone git@github.com:you/project.git && cd project
head -n 1 .env                # #ssenc1 lines ...
gitz init                     # decrypted: .env, secrets/cert.bin, secrets/token.txt
```

With the key loaded in the agent of that machine (`GITZ_SSH_KEY`, `ssh-add`). Run once in
every clone.

## 5. The list: gitz.sh

`gitz.sh` in the root of the repository, committed:

```sh
#!/bin/bash

GITZ_LIST=(
    ".env"
    "secrets/token.txt"
    # comment between elements
    "config/with space.json"
)
```

- one file in each line, the path relative to the root of the repository
- **only files, never a directory**: the list says exactly what is encrypted. A file created
  later next to a listed one is not encrypted until it is added (a commit of such a file
  prints a warning)
- gitz **reads** this file, it never executes it: no variables, no commands. (The filter of
  gitz runs in every git command of every clone; a committed file which is executed there
  would run any code on the machine of everybody who pulls.)
- `gitz.sh` itself is never encrypted
- **a symbolic link is never listed.** git stores the link itself (the path it points to) and
  runs no filter on it, so there is nothing to encrypt. `gitz add` skips every link it meets,
  also one given by name, and says so with what it points to; when the target is inside of
  the repository it prints the `gitz add "<real path>"` which encrypts it

```sh
gitz add <file or directory>...      # on the list
gitz remove <file>...                # off the list
git add gitz.sh <the files>          # both only change gitz.sh: staging is yours to do
```

It can be edited by hand too, with one rule which gitz enforces: **a file which is stored
encrypted can't leave the list silently.** Delete its line, or rename the file, and `git add`
of it is refused until you say what you mean: `gitz add <new path>` or `gitz remove <path>`.

## 6. Is it really encrypted: status, verify

```sh
gitz status
```

```text
ok   gitz.sh: 2 file(s) listed
ok   GITZ_SSH_KEY: /Users/you/.ssh/gitz.pub (SHA256:jxxR...)
ok   ssh-agent: the key is loaded, a signature was made
ok   after a restart (macOS): the passphrase of this key is in the Keychain (for /Users/you/.ssh/gitz)
       ...
ok   filters: defined in .git/config, "* filter=gitz" in .git/info/attributes
ok   hooks: pre-commit, pre-push, post-checkout, post-merge

how this clone is connected with git (written by "gitz init", all of it inside this repository):

  the gitz which git starts (the first one in PATH)
      /Users/you/.gitz/gitz

  /Users/you/project/.git/config
      filter.gitz.process  = gitz filter-process              git sends every file through it: git add (clean), checkout / pull (smudge)
      filter.gitz.required = true                             git fails when gitz fails, it never continues without it
      diff.gitz.textconv   = gitz textconv                    git diff / git log -p of a listed file show plain text
      merge.gitz.driver    = gitz merge %O %A %B %L %P        merges of a listed file work on plain text
      ...

  /Users/you/project/.git/info/attributes   (which files git gives to which filter / diff / merge)
      * filter=gitz
      /.env diff=gitz merge=gitz

  /Users/you/project/.git/hooks   (the hooks git runs)
      pre-commit     gitz hook pre-commit     stops a commit with a listed file stored plain
      ...

  what git answers for the listed files (git check-attr filter diff merge)
      .env   filter=gitz diff=gitz merge=gitz

  outside of this repository (global and system git config): nothing of gitz

.env
    working directory        plain
    staged                   encrypted [SHA256:jxxR...]
    last commit              encrypted [SHA256:jxxR...]
    remote (origin/main)     encrypted [SHA256:jxxR...]
...

fingerprint of the key of GITZ_SSH_KEY, to compare with the list above:
    ssh-keygen -lf "/Users/you/.ssh/gitz.pub" | cut -d " " -f 2
```

The middle part ("how this clone is connected with git") is everything which ties this clone
to gitz:

- **all of it is written by `gitz init`**, which you run once in every clone, right after
  `git clone`. Nothing of it comes with the clone (`.git` is never cloned), and before
  `gitz init` none of it exists: the listed files are then in the working directory as they
  are stored, encrypted
- **`core.hooksPath`**: when it is set in git, `gitz status` shows a `warn` line with its value
  and the file it is set in. It is not an error: the hooks of gitz work from any directory, and
  the `hooks:` line says whether they are there. But when that directory is gone (an absolute path
  and the repository was moved), git runs no hooks and says nothing: correct the path first,
  then `gitz init`
- **`gitz.sh` is the source of truth** for which files are encrypted: it is committed, so
  every clone has the same list. Everything shown here is local wiring derived from it. The
  lines of `.git/info/attributes` are generated (never edit them), and the filter reads
  `gitz.sh` itself in every git command, so an edit of the list works at once
- nothing is summarized: it is read from the disk and from git at that moment. A setting
  which is missing or has another value is named with the value it should have, and
  `gitz init` writes it again

Exit code 1 when anything is wrong: a `FAIL` line (each says what to run), a setting which is
not as `gitz init` writes it, a stored version which is `PLAIN`, or one encrypted for another key.

```sh
gitz verify                      # the last commit
gitz verify origin/main..HEAD    # a range of commits
```

Exit code 1 when a listed file is stored plain in those commits. It needs no key (an encrypted
file is recognized by its first lines), so it is the check for CI:
[example/gitz-verify.yml](example/gitz-verify.yml) is a GitHub action ready to copy.

## 7. Another key: rekey

```sh
ssh-add ~/.ssh/gitz2                         # the new key, next to the current one
gitz rekey ~/.ssh/gitz2                      # every listed file staged for the new key
export GITZ_SSH_KEY="${HOME}/.ssh/gitz2"     # and in the startup file of the shell
git commit -m "gitz rekey" && git push
gitz status                                  # every stored version: the new fingerprint
```

The whole thing to try by hand in a throwaway directory (two temporary keys, a local remote,
a rekey, a fresh clone): [example/rekey/REKEY.md](example/rekey/REKEY.md).

In this order: after `gitz rekey` git can't read the staged files with the old key any more.
Every other clone: change `GITZ_SSH_KEY` there, load the new key, `git pull`.

- every file gets a new data key (all its stored lines change). `--rewrap-only` changes only
  the key lines; whoever had the old key still has the data key
- **the commits made before the rekey still open with the old key.** After a leak change the
  secrets in the files too; only rewriting the history removes the old versions

## 8. What stops what

The goal: **a listed file never gets into git plain.**

| What could go wrong | Stopped by |
|---|---|
| `GITZ_SSH_KEY` not defined, the key not in the ssh-agent | the filter (`required`): `git add`, `git commit -a`, checkout and `git pull` fail with the reason when they have to encrypt or decrypt a file. No flag of git skips it. Files which are not listed don't need the key |
| a broken `gitz.sh`, gitz not installed | the filter, for every file: it can't be known which ones are listed |
| `gitz.sh` edited by hand or changed by a pull | the filter reads the list in every git command |
| a file stored encrypted leaves the list (line deleted, file renamed) | the filter refuses to store it plain; `pre-commit` stops a commit in which a listed path is missing |
| `.git/info/attributes` or the filter in `.git/config` deleted | git stops calling the filter: `pre-commit` stops every commit and says `gitz init`; `gitz status` fails. The next checkout or pull writes the attributes again |
| a plain version staged around the filter (plumbing, `git -c`) | `pre-commit` and `pre-push` look at what is really stored, in every pushed commit |
| the key is not in the agent at push time | `pre-push` |
| `git commit --no-verify`, `git push --no-verify` | the filter still runs; CI (`gitz verify`) |
| a new file next to listed ones | can't be known: `pre-commit` only warns |

What nothing local can stop: **a clone where `gitz init` was never run** has no filter and no
hooks. A listed file replaced there with a plain one can be committed and pushed. Then: CI
fails (`gitz verify`), and the next `git pull` in every clone which has gitz prints
`A LISTED FILE CAME PLAIN`. Repair: `git add --renormalize -- <path>`, commit, push; and treat
what was in the file as leaked.

Two more things to know:

- `git push` runs no filter (it sends commits as they are). There `pre-push` is the guard,
  and before it the filter, which lets no plain listed file into a commit
- gitz puts **every file of the repository** through its filter (`* filter=gitz`), so no
  other filter (git-lfs, git-crypt) can be used in the same repository: `gitz init` stops
  when it finds one

## 9. Env files with encrypted values: GITZ_ENV

A file of `GITZ_LIST` is encrypted as a whole: in git it is unreadable from the first to the last line. `GITZ_ENV` is for env files which should stay **readable in git but for their secrets**: names of the variables, comments and the layout are plain, only values are encrypted. It is what [securenv](https://github.com/stopsopa/securenv) does, compiled into gitz, with the password made from the key of `GITZ_SSH_KEY`.

A second list in `gitz.sh`, pairs `"plain file::encrypted file"`:

```bash
GITZ_LIST=(
    "secrets/token.txt"
)

GITZ_ENV=(
    ".env::.env.enc"
    "config/prod.env::config/prod.env.enc"
)

# optional, ENCODEMASK is the default
GITZ_MASK="ENCODEMASK"
```

```sh
gitz encrypt                 # every pair:  .env     -> .env.enc
gitz decrypt                 # every pair:  .env.enc -> .env       (after a clone or a pull)
gitz encrypt .env            # only the pairs of the given files (either file of a pair names it)
gitz decrypt config/prod.env.enc
```

It is the same as these, where `${PASSWORD}` is what gitz makes from the key:

```sh
securenv encrypt .env .env.enc --mask ENCODEMASK --password="${PASSWORD}"
securenv decrypt .env.enc .env --mask ENCODEMASK --password="${PASSWORD}"
```

```sh
# .env (stays on your machine: put it into .gitignore)      # .env.enc (committed)
ENCODEMASK="/^SECRET_/"                                     ENCODEMASK="/^SECRET_/"
DB_HOST="localhost"                                         DB_HOST="localhost"
SECRET_KEY='abc' # inline comment                           SECRET_KEY="securenv:AzjD7eyL1nao5/ZK..."
## a comment with two #                                     ## securenv:A17QNcu5iHr91M12..."
```

- **What is encrypted**: the value of every variable whose **name** matches the mask, as it is (quotes, an inline comment, all lines of a quoted value which spans lines), and every comment line which starts with `##`. Decrypted, it comes back byte for byte.
- **The mask** is a regular expression, the value of a variable of that env file (`ENCODEMASK`, or the name given in `GITZ_MASK`), else of the environment. It can be written between slashes, and `<dollar>` in it means `$`. No such variable: an error. A mask which matches its own variable is refused (encrypted, nothing could be decrypted with it).
- **The password** is not stored and not asked for: the ssh-agent signs a fixed text with the key of `GITZ_SSH_KEY` and gitz puts the signature through HKDF, the way the files of `GITZ_LIST` get their key. The same key in another clone gives the same password. Another key can't decrypt.
- **Deterministic**: the same file gives the same encrypted file, and one edited value changes one line: clean diffs in git. The price: who sees two versions sees *that* a value did not change.
- **It is automatic, like `GITZ_LIST`**, done by the hooks of gitz (git has no filter which turns one file into another). `git commit`: a plain file which changed is encrypted and its encrypted file goes into that very commit, without the key the commit is stopped (`--no-verify` commits with the old encrypted file). `git pull` / `git checkout`: an encrypted file which changed is decrypted into its plain file. **A plain file with changes of yours which are in no commit is never overwritten**: a warning says how to keep yours (`gitz encrypt <file>`) or take the one from git (`gitz decrypt <file>`). `gitz init` in a new clone creates the plain files. One limit set by git: it decides whether there is anything to commit before it looks at what a hook staged, so a commit in which the encrypted file would be the only change ends with "nothing to commit" and the file staged (gitz says so): run the same `git commit` once more. `gitz encrypt` / `gitz decrypt` do the same by hand at any time; `gitz decrypt` overwrites the plain file.
- `gitz status` lists the pairs: `in sync`, `DIFFERENT`, or which file is missing (it never changes its exit code).
- `gitz rekey <new key>` writes the encrypted files of the pairs again for the new key (another key is another password), and stages them when git tracks them.
- A plain file which git tracks gets a warning from `gitz encrypt` and `gitz status`: it belongs into `.gitignore` (or on `GITZ_LIST`, then git stores it encrypted as a whole).
- A broken `GITZ_ENV` or `GITZ_MASK` is a broken `gitz.sh`: every command says it and git is stopped, like with a broken `GITZ_LIST`.

## Reference

### Commands

| Command | |
|---|---|
| `gitz init` | once in every clone. Creates `gitz.sh` when there is none (from the template), defines the filter, writes the attributes, installs the hooks. In a clone which came with `gitz.sh`: decrypts the listed files. Safe to run again |
| `gitz add <file or directory>...` | puts the files on the list: **only `gitz.sh` is changed, nothing is staged** (`git add gitz.sh <files>` is yours to do; git encrypts a listed file when it is staged). A directory: every file below it as its own line, ignored files are skipped. A symbolic link is skipped and that is said (git stores only the link, there is nothing to encrypt). A file git already tracks gets a new modification time, so `git status` shows it. Then the command of [`GITZ_EVENT_ADD`](#gitz_event_add), when it is defined |
| `gitz remove <file>...` | takes the files off the list: only `gitz.sh` is changed, nothing is staged. Staged afterwards, a file is stored plain from that commit on (the older commits keep the encrypted versions) |
| `gitz status` | the setup, then every listed file on four levels (working directory, staged, last commit, remote) with the key it is encrypted for. Exit code 1 when something is wrong |
| `gitz verify [<commit or range>...]` | exit code 1 when a listed file is stored plain. No key needed |
| `gitz rekey <new key> [--rewrap-only]` | every listed file staged for the new key. The encrypted files of [`GITZ_ENV`](#9-env-files-with-encrypted-values-gitz_env) are written again for it too (and staged when git tracks them) |
| `gitz encrypt [<file>...]` | [`GITZ_ENV`](#9-env-files-with-encrypted-values-gitz_env): plain file -> file with encrypted values, every pair or the pairs of the given files |
| `gitz decrypt [<file>...]` | the other way: encrypted file -> plain file (overwritten, mode `0600`) |
| `gitz --env [export]` | the variables of gitz which are defined, as `NAME=value` lines (`export NAME=value`), after the [env file](#env-file-of-a-repository-gitenv-env) was applied |
| `gitz --help`, `--version` | |
| `gitz --update [<tag> \| --check]` | see [update](#update) |

Called by git, not by you: `gitz filter-process`, `clean`, `smudge`, `textconv`, `merge`, `hook`.

### Environment variables

`gitz --help` shows a block for each of them: what it is for, then `default`, `shell` (what is
defined in this shell) and `used by gitz`, the values between `>` and `<`.

| Variable | Default | |
|---|---|---|
| `GITZ_SSH_KEY` | | **required.** Which key of the ssh-agent: the path of its private key file, of its public key file (`*.pub`), or its fingerprint `SHA256:...` ([the key](#the-key)). Without it everything fails except `gitz init`, `gitz verify`, `--help`, `--version` |
| `SSH_AUTH_SOCK` | | the ssh-agent which has that key loaded |
| `GITZ_EVENT_ADD` | | a command of yours which `gitz add` runs at its end. Not defined: nothing is run. See [GITZ_EVENT_ADD](#gitz_event_add) |
| `GITZ_CHECK_RESTART` | `true` | `false`: `gitz status` doesn't check whether the key comes back after a restart |
| `GITZ_TEMPLATE` | `https://raw.githubusercontent.com/stopsopa/gitz/main/gitz.template.sh` | `gitz init`: where the template of `gitz.sh` comes from, an url or a local file |
| `GITZ_RELEASES` | `https://github.com/stopsopa/gitz/releases` | `gitz --update`: an url or a local directory |
| `GITZ_CONFIRM` | `true` | `false`: `gitz --update` doesn't ask |

A git client which is not started from your shell (an editor, a GUI) sees these variables only
when they are in its environment too. Without them it can't commit in a repository which lists
files: the filter stops it.

### Env file of a repository: .git/.env, .env

What is exported in the shell (`~/.zshrc`, `~/.bashrc`) is for every repository. A file in
one repository can **override** it there, or switch it off:

```sh
# <repository>/.git/.env
GITZ_SSH_KEY="~/.ssh/key_of_this_project"
GITZ_EVENT_ADD=                                # empty: not defined in this repository
```

- gitz looks for **`.git/.env`** first, and when there is none for **`.env`**, both in the
  root of the repository (also when gitz is run in a subdirectory; outside of a repository:
  `.env` of the current directory). The first one which exists is read, the other one is
  not looked at. None: gitz carries on with the shell, and says nothing
- **what the file defines wins over the shell**, also an empty value. Taken are the variables
  gitz reads (the table above) and every other variable whose name starts with `GITZ_`
  (gitz doesn't read those, the command of [`GITZ_EVENT_ADD`](#gitz_event_add) may).
  Everything else in the file is ignored: the `.env` of a project is normally full of other
  things
- it is read at every start of gitz, also the ones git makes: a `GITZ_SSH_KEY` in the file is
  the key the filter uses on `git add` and `git pull`
- the format: `NAME=value`, `export` in front is allowed, `#` comments, values in `"double"`
  or `'single'` quotes. **Nothing is expanded** (`${HOME}` stays as it is: no shell reads the
  file); a `~/` at the beginning of a path is understood by gitz
- **every command says in its first line which file was imported**:
  `/path/.git/.env found and imported: GITZ_SSH_KEY, GITZ_EVENT_ADD`. (Not `gitz --env`, see
  below, and not `gitz --version`.) A file with nothing of gitz in it is not mentioned
- **a `.env` which git tracks is NOT read**, and that is said. A file which comes with a
  clone must not be able to define `GITZ_EVENT_ADD`, a command which gitz would then run on
  your machine. `.git/.env` is never cloned and never pushed: it has no such rule, and it is
  the better place

When an env file is found, `gitz --help` has one more line for every variable, named after
the file (`.git/.env` or `.env`), between `shell` and `used by gitz`:

```text
GITZ_CONFIRM:
  false: gitz --update doesn't ask before replacing the binary
    default       : >true<
    shell         : ><
    .git/.env     : >false<
    used by gitz  : >false<
```

```sh
gitz --env               # NAME=value of every variable of gitz which is defined, as gitz uses it
gitz --env export        # the same as "export NAME=value"
eval "$(gitz --env export)"      # this shell now has what gitz uses in this repository
```

stdout of `gitz --env` has only those lines, so it is safe to `eval`. Which file the values
came from is said on stderr (`# /path/.git/.env found and imported: ...`).

### What gitz writes

How gitz is connected with git: git has three places where it can be told to call another
program, and `gitz init` uses all three, only in the repository it is run in (nothing global).
`gitz status` prints them as they are.

1. **attributes** say for which files: `* filter=gitz` (every file), `diff=gitz merge=gitz`
   (each listed file)
2. **config** says what `gitz` in those attributes means: the command git starts for the
   filter (`git add`, checkout, pull), for a diff, for a merge
3. **hooks** are scripts git runs before a commit and a push, and after a checkout and a pull

| Where | What |
|---|---|
| `gitz.sh` | the list. The only file which is committed |
| `.git/config` | `filter.gitz.*` (`required`), `diff.gitz.textconv`, `merge.gitz.driver` |
| `.git/info/attributes` | a generated block: `* filter=gitz`, and `diff=gitz merge=gitz` for each listed file |
| `.git/hooks/` | `pre-commit`, `pre-push`, `post-checkout`, `post-merge`. A hook which was there is kept as `<name>.pre-gitz` and called first |
| `.git/gitz/` | which paths `gitz remove` allowed to be stored plain |

### Update

```sh
gitz --update            # to the latest release
gitz --update v0.1.0     # to the given one (also an older one)
gitz --update --check    # only say whether there is something newer
```

All or nothing: the checksum of the download is verified against `SHA256SUMS.txt` of the
release, the new binary is started and asked for its version before the installed one is
replaced, and once more after. A local build (`gitz dev`) refuses to update.

### Docker

The releases are bare binaries (not archives), so one line of a Dockerfile downloads one,
verifies its checksum and makes it executable.

```dockerfile
# syntax=docker/dockerfile:1
FROM debian:13.2-slim

ADD --checksum=sha256:ae44bb6eb74911a3beed3eb6f2894b050c869753e35497196b4cc2fa84415d2f --chmod=755 \
    https://github.com/stopsopa/gitz/releases/download/v0.3.1/gitz-linux-x64 \
    /usr/local/bin/gitz
```

- **The build fails when the checksum doesn't match.** The hash is pinned in the Dockerfile on purpose, not
  downloaded next to the binary: a `SHA256SUMS.txt` fetched from the same place as the file would prove nothing.
- The version is in the url, the hash belongs to that one file: **change both together**. Both are on the page
  of the release (https://github.com/stopsopa/gitz/releases), in the table "SHA-256 Checksums" at its bottom.
  The example is `v0.3.1`, `gitz-linux-x64`; for arm64 it is
  `gitz-linux-arm64`, `c79c517eac7405956c52cd0c3b9f833f8a763182af4ffd3a6ae2745a1d5b89e7`.
- **The image has to be a glibc one, glibc 2.39 or newer**: debian 13+, ubuntu 24.04+ (in debian 12 the binary
  of `v0.3.1` stops with `version GLIBC_2.39 not found`). The binary is linked
  dynamically (`libc.so.6`, `libgcc_s.so.1`), so it doesn't start in alpine (musl), in `scratch`, nor in
  distroless `static` / `base` (`cc` has both libraries).
- `--chmod=755` is needed: a file added from a url gets the permissions `600`.
- `ADD --checksum` needs BuildKit (the default builder of current docker) and the Dockerfile syntax 1.6+,
  the first line (`# syntax=docker/dockerfile:1`) asks for the current one.
- Don't use `gitz --update` in an image: the next build would bring the pinned version back.

#### Both architectures

One Dockerfile for amd64 and arm64 (`docker build --platform linux/amd64,linux/arm64 ...`, or just whatever the
machine is): one stage per architecture, each with its own line, and docker picks the stage by `TARGETARCH`.
Only the picked one is built, so only one binary is downloaded.

```dockerfile
# syntax=docker/dockerfile:1

FROM scratch AS gitz-amd64
ADD --checksum=sha256:ae44bb6eb74911a3beed3eb6f2894b050c869753e35497196b4cc2fa84415d2f --chmod=755 \
    https://github.com/stopsopa/gitz/releases/download/v0.3.1/gitz-linux-x64 \
    /gitz

FROM scratch AS gitz-arm64
ADD --checksum=sha256:c79c517eac7405956c52cd0c3b9f833f8a763182af4ffd3a6ae2745a1d5b89e7 --chmod=755 \
    https://github.com/stopsopa/gitz/releases/download/v0.3.1/gitz-linux-arm64 \
    /gitz

# TARGETARCH is defined by docker for the platform the image is built for: amd64 | arm64
FROM gitz-${TARGETARCH} AS gitz

FROM debian:13.2-slim

COPY --from=gitz /gitz /usr/local/bin/gitz
```

#### Using it in a container

```dockerfile
# gitz starts git for everything it does
RUN apt-get update \
 && apt-get install -y --no-install-recommends git ca-certificates \
 && rm -rf /var/lib/apt/lists/*
```

- **`gitz verify` needs no key**: the binary and `git` are everything a CI image needs.
- Everything else (`gitz init` in a clone, `git add`, `git pull`) needs the key, and the key is in the ssh-agent
  of the host: give the socket of that agent to the container and name the key by its fingerprint, then no key
  file is needed inside ([the key](#the-key)):

  ```sh
  docker run -it \
    -v "${SSH_AUTH_SOCK}:/ssh-agent" -e SSH_AUTH_SOCK="/ssh-agent" \
    -e GITZ_SSH_KEY="SHA256:uy1Sqt1s..." \
    ...
  ```

  Docker Desktop (macOS) has its own path for the agent of the host:
  `-v /run/host-services/ssh-auth.sock:/ssh-agent`.
- Don't put a private key in an image, and don't run `gitz init` in a `RUN` to bake decrypted files in:
  they would stay plain in a layer of the image.
- No agent of the host to give (a server, CI), only the key as a file: mount the key and start an agent
  inside of the container, [DOCKER.md](DOCKER.md).

#### Without BuildKit

The same with what every docker can do - download, verify, in one `RUN` (it needs `curl` and `sha256sum` in the image;
two spaces between the hash and the name of the file are required by `sha256sum -c`):

```dockerfile
RUN curl -fsSL -o /usr/local/bin/gitz https://github.com/stopsopa/gitz/releases/download/v0.3.1/gitz-linux-x64 \
 && echo "ae44bb6eb74911a3beed3eb6f2894b050c869753e35497196b4cc2fa84415d2f  /usr/local/bin/gitz" | sha256sum -c - \
 && chmod 755 /usr/local/bin/gitz
```

### Development

```sh
/bin/bash compile.sh          # bin/<arch>/gitz  (clones the encryption library to __linked/encrypt)
/bin/bash tests/test.sh       # cargo test + tests/001 ... 010, each explained in tests/NNN/EXPLANATION.md
/bin/bash example/auto.sh     # the guide example/SUMMARY.md as one script, 31 checked steps
```

The tests use two real repositories (a working one and its remote) and a private ssh-agent
each; nothing of your git config, keys or agent is used. `example/auto.sh` run by hand uses
the agent of your terminal (it loads two example keys and takes them out again).

Release: nobody types a version, a tag or a changelog. Commits on `main` written as
[Conventional Commits](https://www.conventionalcommits.org) (`feat:` = minor, `fix:` = patch)
keep the pull request "chore(main): release x.y.z" up to date, and merging it is the release:
tests, binaries for three platforms, the GitHub release with the checksum commands ready to
copy. All of it: [RELEASE.md](RELEASE.md), the versions: [CHANGELOG.md](CHANGELOG.md).

The plan this was built from: [PLAN.md](PLAN.md).

Setups to decode the listed files where there is no terminal of yours:

- [DOCKER.md](DOCKER.md): in any docker container. What the Dockerfile and the entrypoint need, so that a
  mounted private ssh key is loaded into an ssh-agent inside of the container and `gitz init` decrypts
- [GITHUB_ACTIONS.md](GITHUB_ACTIONS.md): in a workflow of GitHub Actions, the key as a secret of the repository
- [example/git_in_docker/GIT_IN_DOCKER.md](example/git_in_docker/GIT_IN_DOCKER.md): for a machine without an
  ssh-agent and without gitz. One image with git, gitz and an ssh-agent of its own; one or more pairs of ssh keys
  are mounted and every command is run through it (`docker run ... gitz-git git clone ...`, `... gitz init`,
  `... git push`). Tried by hand in a throwaway directory, from building the image to a rekey to another key;
  then with your own keys and repositories:
  [example/git_in_docker/DOCKER_GIT.md](example/git_in_docker/DOCKER_GIT.md)

# GITZ_EVENT_ADD

A command of yours which `gitz add` runs at its end, with the list of the files it just
added. **Not defined: gitz does nothing about it, nothing at all**: no process, no output.

For every repository, in `~/.zshrc` or `~/.bashrc`:

```sh
export GITZ_EVENT_ADD="/bin/bash ${HOME}/.gitz/GITZ_EVENT_ADD.sh"
```

For one repository only, or to switch it off there, in its
[`.git/.env`](#env-file-of-a-repository-gitenv-env) (it wins over the shell):

```sh
GITZ_EVENT_ADD="/bin/bash shell/GITZ_EVENT_ADD.sh"
```

Then:

```sh
gitz add .env secrets/
# ... what gitz add prints ...
# ==== GITZ_EVENT_ADD="/bin/bash /Users/you/.gitz/GITZ_EVENT_ADD.sh" === start ===
# stdout: .prettierignore found, paths go between the two lines '# gitz'
# stdout: .prettierignore ADD config/secret.json
# stderr: a warning of the script
# ==== GITZ_EVENT_ADD="/bin/bash /Users/you/.gitz/GITZ_EVENT_ADD.sh" === end ===
```

which is this call, in the directory `gitz add` was run in:

```sh
printf '.env\nsecrets/cert.bin\nsecrets/token.txt\n' | /bin/bash /Users/you/.gitz/GITZ_EVENT_ADD.sh
```

## What the command gets

| | |
|---|---|
| stdin | the paths of the files which were added, **one path in each line** |
| the paths | relative to the root of the repository, exactly as written in `gitz.sh`, without `./` at the beginning. A directory given to `gitz add` arrives as its files. A file which was already on the list is not among them |
| working directory | the directory `gitz add` was run in. The value is run as it is written: a relative path in it (`../tools/added.sh`) is relative to that directory |
| `GITZ_ROOT` | the root of the repository (what the paths are relative to) |
| `GITZ_EVENT` | `ADD` |
| arguments | only the ones written in the value. gitz adds none |

Stdin and not arguments: the arguments of a program have a size limit of the operating
system (about 1 MiB on macOS, together with the environment), a list on stdin has none. One
line is always exactly one path: a path on the list of gitz can't contain a new line.

## When it runs

Only after `gitz add` **really changed `gitz.sh`**: new paths were written to the list. Not
when every given file was already on the list, and not when `gitz add` failed (`gitz.sh` is
then put back as it was). `gitz add` stages nothing, so at that moment the files are on the
list and git has not been given them yet.

## Its output and its exit code

- everything the command prints is shown in the frame while it runs, every line marked
  `stdout: ` or `stderr: `. The whole frame goes to the stdout of gitz. Lines of one stream
  keep their order; which of two lines of different streams comes first is not guaranteed
- **the exit code of the command is the exit code of `gitz add`.** When it is not 0, gitz
  says so on stderr. The event runs after the work: the files stay on the list, nothing is
  taken back
- the value is a command line, as you would type it: a program and its arguments, quotes
  work (`"/bin/bash \"${HOME}/my scripts/added.sh\" --notify"`)

## An example: shell/GITZ_EVENT_ADD.sh

[shell/GITZ_EVENT_ADD.sh](https://github.com/stopsopa/gitz/blob/main/shell/GITZ_EVENT_ADD.sh)
writes the added paths also to the ignore files of other tools, so that e.g. a formatter
doesn't reformat a file which is stored encrypted.

```sh
mkdir -p ~/.gitz
curl -fL -o ~/.gitz/GITZ_EVENT_ADD.sh https://raw.githubusercontent.com/stopsopa/gitz/main/shell/GITZ_EVENT_ADD.sh
```

Two variables say what it works with. Each has a default in the script and can be given from
outside, as a list separated with `:`:

| Variable | Default | |
|---|---|---|
| `GITZ_IGNORE_FILES` | `.prettierignore` | the ignore files to write to. Empty: nothing to do, the script says so and ends with exit code 0 |
| `GITZ_EXTENSIONS` | `.json:.ts:.js:.tsx:.jsx` | only added files which end with one of these are written. Every other added file gets a line `SKIP <path> ...`. Defined and empty (`GITZ_EXTENSIONS=""`): every added file |

```sh
# for every repository: ~/.zshrc or ~/.bashrc
export GITZ_IGNORE_FILES=".prettierignore:.eslintignore"
export GITZ_EXTENSIONS=".json:.ts:.js:.tsx:.jsx:.md"

# for one repository: its .git/.env (it wins over the shell)
GITZ_IGNORE_FILES=".prettierignore:tools/.myignore"
```

gitz itself doesn't read these two, but it takes **every `GITZ_*` variable** of the
[env file](#env-file-of-a-repository-gitenv-env) of a repository, so they reach the script
from there too (`gitz --env` lists them).

What the script does:

- it prints the two lists, then one line for each file of `GITZ_IGNORE_FILES`: found or not.
  A file which doesn't exist is skipped, never created
- it reads the paths from stdin one by one. A path whose extension is not wanted: `SKIP`.
  Else, for each file which was found: a path which is not in it yet is added, with a line
  `<file> ADD <path>`
- where: always **between the two lines `# gitz`**, at the end of the paths which are already
  there. A file without these lines gets the two of them at its end, with the path between
  (only when there is a path to add). Exactly two such lines or none: one, or three and more,
  is an error (exit code 1) before anything is changed
- the files are looked for from the directory `gitz add` was run in, as they are written:
  run `gitz add` where the ignore files are, or put a `cd` at the top of the script

The smallest command, to start your own from:

```sh
# added.sh: called by gitz after "gitz add", the added files on stdin, one path in each line
COUNT="0"
while IFS= read -r FILE; do
  COUNT="$((COUNT + 1))"
  echo "  ${FILE}"
done
echo "gitz added ${COUNT} file(s), root of the repository: ${GITZ_ROOT}"
# exit 1     # would make "gitz add" end with exit code 1
```
