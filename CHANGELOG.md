# Release Notes

Written by [release-please](https://github.com/googleapis/release-please) from the commit messages: a new section is added on top when the release pull request is merged, the same text is the top of the GitHub release page. See [RELEASE.md](RELEASE.md). The sections up to `v0.0.4` were written by hand, and `v0.1.0` - `v0.3.2` have none: see their [release pages](https://github.com/stopsopaorg/gitz/releases).

## [1.0.1](https://github.com/stopsopaorg/gitz/compare/v1.0.0...v1.0.1) (2026-12-28)


### Bug Fixes

* **update:** point gitz to its new home github.com/stopsopaorg/gitz ([6cf9dda](https://github.com/stopsopaorg/gitz/commit/6cf9dda4c8a85c0535c805f6d1b67b071513d2c4))

## [1.0.0](https://github.com/stopsopaorg/gitz/compare/v0.7.0...v1.0.0) (2026-12-27)


### ⚠ BREAKING CHANGES

* **env:** pairs "plain::encrypted" in GITZ_ENV and the commands gitz encrypt / gitz decrypt are removed. Write the path of the plain file alone into GITZ_ENV, take it out of .gitignore, git add it, and git rm the .env.enc file.

### Features

* **env:** add GITZ_ENV pairs with gitz encrypt and gitz decrypt ([794c52d](https://github.com/stopsopaorg/gitz/commit/794c52d8e91ebdb0619c762c9f7a4f91c67e5642))
* **env:** GITZ_ENV lists the files themselves, encrypted by the filter of git ([1b0e4d9](https://github.com/stopsopaorg/gitz/commit/1b0e4d9496a6b36bee2d7e849b7372f6609df85c))
* **xx:** ask what to do when ghrunner is called without an argument ([5212688](https://github.com/stopsopaorg/gitz/commit/52126883252d9815570687f3de9db6e662bdefcb))
* **xx:** keep the ghrunner menu open until esc ([fffd9c4](https://github.com/stopsopaorg/gitz/commit/fffd9c4b1eb6265da2587375e500f34fca8dbf04))
* **xx:** make running / not running stand out in ghrunner status ([ebe7b2b](https://github.com/stopsopaorg/gitz/commit/ebe7b2bf5ae43f48d7fbdce566ea92d8621253a3))
* **xx:** name the skill in ghrunner status ([49a1dfb](https://github.com/stopsopaorg/gitz/commit/49a1dfba1e9ce27cb15f07d0ae358754f04baabd))
* **xx:** print the link to the setup guide in ghrunner status ([e3ba450](https://github.com/stopsopaorg/gitz/commit/e3ba45044d0946598a7197cb7ae6bf2c8c4c06a9))
* **xx:** print the runners page of github in ghrunner status ([0a09303](https://github.com/stopsopaorg/gitz/commit/0a093039835adc9589e090ff0bd9c6f241aec02b))
* **xx:** stop the self-hosted runner after idle minutes ([5cc1c81](https://github.com/stopsopaorg/gitz/commit/5cc1c81e5c7d7b02a98790f29f7999ce84f66411))


### Bug Fixes

* **ci:** skip the cargo cache on the self-hosted runner ([ba93dbf](https://github.com/stopsopaorg/gitz/commit/ba93dbf430b48d224d9f26a2d9306ed9bcfd5cad))
* **env:** say to commit once more when the encrypted file is the only change ([dc4ab81](https://github.com/stopsopaorg/gitz/commit/dc4ab813ba88de86e0f1ef768ab45383d8a3626a))
* **xx:** say how to start the runner by hand when start fails ([1210d3a](https://github.com/stopsopaorg/gitz/commit/1210d3a662a358e4f669fc97db965f76c03ff578))
* **xx:** start the runner without nohup ([5c9baba](https://github.com/stopsopaorg/gitz/commit/5c9baba2c15e9f1e66cb17855286b914b18ada75))
* **xx:** stop the runner with the term signal, then kill ([799f4c0](https://github.com/stopsopaorg/gitz/commit/799f4c0190c20efa21ea47e58134d6415f903983))

## [0.7.0](https://github.com/stopsopaorg/gitz/compare/v0.6.0...v0.7.0) (2026-12-27)


### Features

* **xx:** keep the ghrunner menu open until esc ([fffd9c4](https://github.com/stopsopaorg/gitz/commit/fffd9c4b1eb6265da2587375e500f34fca8dbf04))
* **xx:** stop the self-hosted runner after idle minutes ([5cc1c81](https://github.com/stopsopaorg/gitz/commit/5cc1c81e5c7d7b02a98790f29f7999ce84f66411))


### Bug Fixes

* **ci:** skip the cargo cache on the self-hosted runner ([ba93dbf](https://github.com/stopsopaorg/gitz/commit/ba93dbf430b48d224d9f26a2d9306ed9bcfd5cad))
* **xx:** say how to start the runner by hand when start fails ([1210d3a](https://github.com/stopsopaorg/gitz/commit/1210d3a662a358e4f669fc97db965f76c03ff578))
* **xx:** start the runner without nohup ([5c9baba](https://github.com/stopsopaorg/gitz/commit/5c9baba2c15e9f1e66cb17855286b914b18ada75))
* **xx:** stop the runner with the term signal, then kill ([799f4c0](https://github.com/stopsopaorg/gitz/commit/799f4c0190c20efa21ea47e58134d6415f903983))

## [0.6.0](https://github.com/stopsopaorg/gitz/compare/v0.5.0...v0.6.0) (2026-12-27)


### Features

* **xx:** ask what to do when ghrunner is called without an argument ([5212688](https://github.com/stopsopaorg/gitz/commit/52126883252d9815570687f3de9db6e662bdefcb))
* **xx:** print the runners page of github in ghrunner status ([0a09303](https://github.com/stopsopaorg/gitz/commit/0a093039835adc9589e090ff0bd9c6f241aec02b))

## [0.5.0](https://github.com/stopsopaorg/gitz/compare/v0.4.0...v0.5.0) (2026-12-27)


### Features

* **env:** add GITZ_ENV pairs with gitz encrypt and gitz decrypt ([794c52d](https://github.com/stopsopaorg/gitz/commit/794c52d8e91ebdb0619c762c9f7a4f91c67e5642))

## [0.4.0](https://github.com/stopsopaorg/gitz/compare/v0.3.2...v0.4.0) (2026-12-27)


### Features

* **env:** add GITZ_ENV pairs with gitz encrypt and gitz decrypt ([794c52d](https://github.com/stopsopaorg/gitz/commit/794c52d8e91ebdb0619c762c9f7a4f91c67e5642))

## v0.0.4

**The first event: `GITZ_EVENT_ADD`**, a command of yours which `gitz add` runs at its end. Everything about it: [README, GITZ_EVENT_ADD](https://github.com/stopsopaorg/gitz#gitz_event_add).

```sh
export GITZ_EVENT_ADD="/bin/bash path/to/script.sh"
```

- Not defined: gitz does nothing about it, no process, no output.
- The value is a command line. gitz runs it **in the directory `gitz add` was run in** and gives it **the paths of the files which were added on its stdin, one path in each line**, relative to the root of the repository (a directory given to `gitz add` arrives as its files). Stdin and not arguments: arguments have a size limit of the operating system, a list on stdin has none (tested with 3000 files).
- Only when `gitz add` really changed `gitz.sh` (new paths written to the list): not when nothing was new, not when `gitz add` failed and the list was put back. Files which were already on the list are not in it.
- Everything the command prints is shown in a frame, every line marked with its stream:

  ```
  ==== GITZ_EVENT_ADD="/bin/bash path/to/script.sh" === start ===
  stdout: ...
  stderr: ...
  ==== GITZ_EVENT_ADD="/bin/bash path/to/script.sh" === end ===
  ```

- **The exit code of the command is the exit code of `gitz add`.** The files stay on the list: the event runs after the work.
- `GITZ_EVENT=ADD` and `GITZ_ROOT=<root of the repository>` are set for the command. A command which doesn't read its stdin works too.
- **An example command: `shell/GITZ_EVENT_ADD.sh`.** It writes the added paths to the ignore files of other tools, always between two `# gitz` lines (a file without them gets the two lines at its end, with the first added path); a path which is already there is not added. Two lists, each with a default and each can be given from outside, separated with `:`: `GITZ_IGNORE_FILES` (default `.prettierignore`; empty: nothing to do, exit code 0) and `GITZ_EXTENSIONS` (default `.json:.ts:.js:.tsx:.jsx`: only added files with these extensions are written, the others get a `SKIP` line; empty: every file).

**`gitz add` and `gitz remove` change only `gitz.sh`: they stage nothing any more.** What goes into a commit is the decision of the user, like with every other change.

- Before, `gitz add` staged the added files (encrypted) and `gitz.sh`, and `gitz remove` staged the files plain. Now both print `nothing was staged, that is yours to do: git add gitz.sh and the added files`. A listed file is encrypted when git stages it (`git add`, `git commit -a`): that is the work of the filter, as before.
- A file which git already tracks gets a new modification time (its content is not touched), so `git status` shows it as modified and a plain `git add` stages it the new way. Without it git would not look at an unchanged file again.
- Nothing can slip through in between: a commit with the new `gitz.sh` and a listed file still plain, or missing, is stopped by `pre-commit`, as before.
- `gitz rekey` still stages (it rewrites the staged versions, that is what it is for), and `gitz init` in a clone still decrypts the working files.

**An env file for one repository: `.git/.env`, else `.env`.**

- gitz looks for `.git/.env`, and when there is none for `.env`, in the root of the repository (outside of a repository: `.env` of the current directory). The first one which exists is read.
- **What it defines wins over the shell**, for the variables gitz reads and for every other variable which starts with `GITZ_` (for the commands gitz starts, like `GITZ_IGNORE_FILES` of the example script). Everything else in the file is ignored. An empty value switches a variable off in that repository. So a `GITZ_SSH_KEY` or a `GITZ_EVENT_ADD` exported for every repository can be different in one of them, also for the filter and the hooks which git starts.
- Every command says in its first line which file was imported: `/path/.git/.env found and imported: GITZ_SSH_KEY`. No file: nothing is said, gitz carries on.
- **A `.env` which git tracks is not read**, and that is said: a file which comes with a clone must not be able to define a command which gitz runs. `.git/.env` is never cloned.
- When an env file is found, `gitz --help` has for every variable one more line, named after the file (`.git/.env     : >...<` or `.env          : >...<`), between `shell` and `used by gitz`.

**`gitz --env`, `gitz --env export`**: the variables of gitz which are defined, with the values gitz uses after the env file was applied, as `NAME=value` (`export NAME=value`) lines. stdout has only those lines (`eval "$(gitz --env export)"`), where they came from is on stderr.

**Symbolic links in `gitz add`** are skipped, and that is said: `skipped, a symbolic link (-> ../doc): dir/doc`, with the reason (git stores only the link and runs no filter on it, there is nothing to encrypt) and where it leads: the `gitz add "<real path>"` for a target inside of the repository, or that it is outside, or that it doesn't exist. Before, a link to a directory was skipped without a word and a link to a file ended in a misleading error. `pre-commit` no longer warns about links as "plain files next to encrypted ones".

**`gitz --help`: the env vars are not a table any more.** A table is as wide as its longest value and wraps into something unreadable in a terminal. Now one block for each variable: its name, what it is for (wrapped), then `default`, `shell` and `used by gitz`, each value between `>` and `<`. No line of the help is longer than 100 characters.

**`gitz status | head -n 1`** (any command whose reader closes the pipe) ends quietly, not with a panic message.

Two instructions for an AI agent, to do the same in other programs: `REFORMAT.md` (the layout of the env vars in `--help`) and `ENV_VARS.md` (the env file and `--env`).

## v0.0.3

**`gitz status`: will the key be in the ssh-agent again after a restart.** A key loaded with `ssh-add` lives in the memory of the agent, and the agent starts empty after every login. A new line after the `ssh-agent` line says what will bring the key back:

- **macOS**: `ok` (green) or `no` (red) for "the passphrase of this key is in the Keychain".
  - The Keychain items of ssh are not visible to the `security` command, so gitz asks `ssh-add` itself: it starts a throwaway ssh-agent on its own socket, lets `/usr/bin/ssh-add --apple-load-keychain` load into it, looks at what arrived and stops it. The agent of the user is not touched. It takes about a second.
  - `no`: the command which stores the passphrase, `/usr/bin/ssh-add --apple-use-keychain "<private key>"`.
  - It works also when `GITZ_SSH_KEY` is only a fingerprint: the check gives the path of the stored key.
  - A key without a passphrase has nothing to store, and is said to be so (read from the part of the private key file which is not encrypted).
- **Linux**: `??`, gitz says that it can't check it (nothing common records which keys an agent gets after a login), with the ways to do it: a line in `~/.profile`, the program `keychain`, the key wallet of the desktop. It notes when the agent of the session is GNOME Keyring.
- **Both**: whether a startup file of the shell (`~/.zprofile`, `~/.zshrc`, `~/.zlogin`, `~/.bash_profile`, `~/.bashrc`, `~/.profile`) runs `ssh-add` at all, with the line to add.
- The line **never changes the exit code** of `gitz status`: it is about the next restart, not about what works now.
- **New env var `GITZ_CHECK_RESTART`** (default `true`): `false` switches the line off. It is in the table of `gitz --help`. The tests and `example/auto.sh` use it, so they never read the Keychain of whoever runs them.
- README, "The key": how to make the key come back after a restart, on macOS and on Linux.

## v0.0.2

**`gitz status` shows how the clone is connected with git:**

- A new part between the health lines and the list of files, read from the disk and from git at that moment, nothing summarized:
  - which `gitz` git starts (the first one in `PATH`)
  - every setting of `.git/config` (`filter.gitz.*`, `diff.gitz.textconv`, `merge.gitz.*`) with its value and what it is for
  - the lines of the block of gitz in `.git/info/attributes`
  - the hooks, in the directory git really takes them from; a hook which was there before (`<name>.pre-gitz`) is shown as called first
  - what git itself answers for every listed file (`git check-attr filter diff merge`): a file whose filter is not `gitz` is marked `NOT ENCRYPTED by git add`
  - paths `gitz remove` allowed to be stored plain, when there are any
  - anything of gitz in the global or system git config (normally nothing)
- A setting which is missing or has another value is named with the value it should have, and `gitz status` ends with exit code 1. `gitz init` repairs it.
- The part says that `gitz init` writes all of it (once in every clone, right after `git clone`) and that `gitz.sh` is the source of truth.
- **`pre-commit` stops every commit when the filter is not set up any more** (`.git/info/attributes` deleted, or the filter removed from `.git/config`), and says `gitz init`. Before, it only said that a listed file is stored plain and advised `git add --renormalize`, which does nothing while the filter is off.

Also in this release:

- **`GITZ_SSH_KEY` can be the path of the private key file**, next to the path of the public key file and the fingerprint. It only names the key: the ssh-agent signs, the private key file is never used to sign and its passphrase is never needed (only its public part is read: from the `.pub` next to it, else from the part of the file which is not encrypted). The same for `gitz rekey <new key>`.
- GitHub actions of the workflow moved to versions which run on Node 24.

## v0.0.1

The first release.

- **`gitz init`**, once in every clone: creates `gitz.sh` (the list of encrypted files), defines the filter of gitz in `.git/config`, writes `* filter=gitz` to `.git/info/attributes`, installs four hooks. Nothing outside of the repository is changed.
- **`gitz add`**, **`gitz remove`**: files on and off the list, staged encrypted / plain. A directory is added as one line for each file.
- **Plain git after that**: `git add` encrypts, checkout and `git pull` decrypt, `git diff` shows plain text, merges and conflicts work on plain lines.
- **Encryption**: format `ssenc1` of [stopsopa/encrypt](https://github.com/stopsopa/encrypt), compiled in. Text line by line (an edit changes only the edited lines of the stored file), binary files as a blob. The key comes from the ssh-agent (`GITZ_SSH_KEY`).
- **Guards**: the filter is `required` (a misconfigured gitz stops git), a file which is stored encrypted can't silently go plain, `pre-commit` and `pre-push` check what is really stored, `gitz verify` does the same without a key (CI).
- **`gitz status`**: is everything set up, and for which key every stored version is encrypted.
- **`gitz rekey <new key>`** (`--rewrap-only`).
- **`gitz --update`**, `gitz --help` with the table of env vars.
