# Test 007: reading and merging encrypted files

What git stores for a listed file is one base64 token for each line. Without help a diff of
it is unreadable and a merge would put conflict markers around tokens. gitz registers a
`textconv` (for diffs) and a merge driver (for merges) for every listed file. Two clones
(`a`, `b`) of one remote, one listed file with five lines.

- `git diff`, `git diff --cached` and `git log -p` show the **plain** changed lines.
  The same commit with `--no-textconv` is exactly one encrypted line removed and one added.
- `git log -p` **without the key** in the agent is stopped (exit code 128) with the `ssh-add`
  to run: git decrypts a stored version through the filter before it shows a diff of it.
- **A merge without conflicts**: `a` edits line 2, `b` edits line 5, `git pull` in `b`
  merges both. The result is plain in the working directory and stored encrypted; it is
  pushed and arrives in `a`.
- **A conflict**: both edit line 3. The conflict markers are around the plain lines
  (`line3 B` / `line3 A`). After resolving: commit and push store the file encrypted, and
  the temporary plain files the merge driver used inside `.git` are gone.
