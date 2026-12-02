# Release Notes

Each release has its own `## vX.Y.Z` section. The release workflow copies the section matching the pushed tag to the top of the GitHub release page (`bash/release_notes.sh`), so add the section before running `tag.sh` (`xx publish`). To see the page before releasing: `xx "release notes preview" vX.Y.Z`.

## v0.1.0

The first release.

- **`gitz init`**, once in every clone: creates `gitz.sh` (the list of encrypted files), defines the filter of gitz in `.git/config`, writes `* filter=gitz` to `.git/info/attributes`, installs four hooks. Nothing outside of the repository is changed.
- **`gitz add`**, **`gitz remove`**: files on and off the list, staged encrypted / plain. A directory is added as one line for each file.
- **Plain git after that**: `git add` encrypts, checkout and `git pull` decrypt, `git diff` shows plain text, merges and conflicts work on plain lines.
- **Encryption**: format `ssenc1` of [stopsopa/encrypt](https://github.com/stopsopa/encrypt), compiled in. Text line by line (an edit changes only the edited lines of the stored file), binary files as a blob. The key comes from the ssh-agent (`GITZ_SSH_KEY`).
- **Guards**: the filter is `required` (a misconfigured gitz stops git), a file which is stored encrypted can't silently go plain, `pre-commit` and `pre-push` check what is really stored, `gitz verify` does the same without a key (CI).
- **`gitz status`**: is everything set up, and for which key every stored version is encrypted.
- **`gitz rekey <new key>`** (`--rewrap-only`).
- **`gitz --update`**, `gitz --help` with the table of env vars.
