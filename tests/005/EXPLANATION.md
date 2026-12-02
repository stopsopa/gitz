# Test 005: the guards which read what is stored

The filter (test 004) can't see everything: a staged version can be written around it with
plumbing, hooks can be skipped, and a clone where `gitz init` was never run has neither
filter nor hooks. This test walks through those holes and checks who catches what.

1. **A plain version of a listed file is staged with `git update-index`** (the clean filter
   never runs): `pre-commit` stops the commit.
2. **`git commit --no-verify`** skips that hook, the plain version is in a commit now:
   `gitz verify` exits with 1 and names the commit and the file; `pre-push` stops the push
   and the remote stays exactly as it was.
3. A later commit which encrypts the file again (`git add --renormalize`) does not make the
   push pass: **every pushed commit is checked**, not only the last one. Only when the plain
   commit is gone (here: `git reset --soft` and one new commit) the push goes through.
4. **The key is not in the agent at push time**: `pre-push` stops the push with the `ssh-add`
   to run.
5. **A new file is committed into a directory which has listed files**: gitz can't know
   whether it is a secret, so `pre-commit` only warns. A new file elsewhere: no warning.
6. **A clone without `gitz init`** replaces a listed file with a plain one and pushes it:
   nothing on that machine stops it (this is the documented limit). Then:
   - `gitz verify` without any key and without an agent (what a CI job runs) exits with 1
   - the next `git pull` in a clone which has gitz prints `A LISTED FILE CAME PLAIN`
   - `git add --renormalize`, commit, push from there puts it back encrypted
7. **`.git/info/attributes` is deleted**: git doesn't call the filter any more, `git add`
   stages a listed file plain. `pre-commit` stops the commit and says that the filter is not
   set up (`gitz init`); `gitz status` shows the same. `gitz init` writes the file again,
   `git add --renormalize` stages the file encrypted.
