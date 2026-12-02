# Release Notes

Each release has its own `## vX.Y.Z` section. The release workflow copies the section matching the pushed tag to the top of the GitHub release page (`bash/release_notes.sh`), so add the section before running `tag.sh` (`xx publish`). To see the page before releasing: `xx "release notes preview" vX.Y.Z`.

## v0.0.2

**`gitz status` shows how the clone is connected with git** (not committed yet: the staged changes in `src/commands.rs`, `src/repo.rs`, `src/guard.rs`):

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
- **`gitz status`: will the key be in the ssh-agent after a restart.** macOS: `ok` / `no` for "the passphrase of this key is in the Keychain" (checked by loading the keys of the Keychain into a throwaway ssh-agent, the agent of the user is not touched), with the commands to store it (`/usr/bin/ssh-add --apple-use-keychain <key>`) and to load it at login. Linux: says that it can't be checked, with the ways to do it. Both: whether a startup file of the shell runs `ssh-add`. It never changes the exit code; `GITZ_CHECK_RESTART=false` switches it off.
- **`pre-commit` stops every commit when the filter is not set up any more** (`.git/info/attributes` deleted, or the filter removed from `.git/config`), and says `gitz init`. Before, it only said that a listed file is stored plain and advised `git add --renormalize`, which does nothing while the filter is off.

Already committed after `v0.0.1`:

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
