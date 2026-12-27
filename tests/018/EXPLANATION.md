# Test 018: GITZ_ENV is automatic (the hooks)

A file of `GITZ_LIST` is encrypted by git itself (the filter). A pair of `GITZ_ENV` is two
files, git has no filter for that, so the hooks of gitz keep them together: **nobody has to
run `gitz encrypt` / `gitz decrypt`**. This test never runs them, except where it says so.

Repository `a` with one pair `.env::.env.enc`, `.env` ignored by git.

**git commit (pre-commit) encrypts:**

- the first commit after the pair was listed: `.env.enc` is created and is part of that commit
- a commit of something else, `.env` not changed: nothing is said and no key is needed (the key
  is not in the agent in that step): `.git/gitz/env-sync` remembers the two files which were
  in sync
- `.env` changed and no key in the agent: the commit is stopped (it would go out with an old
  `.env.enc`), the message names `git commit --no-verify` as the way around
- with the key: `git commit -a` writes and commits the new `.env.enc`
- only `.env` changed, nothing else in the commit: the limit of git. It decides whether there
  is anything to commit before it looks at what the hook staged, so the first `git commit`
  ends with "nothing to commit" (exit code 1) and `.env.enc` staged; gitz prints a note saying
  to run the same commit once more, and the second one takes it
- `gitz encrypt` by hand and no `git add .env.enc`: the next commit stages it itself

**clone, git pull (gitz init, post-merge) decrypt:**

- a clone: `gitz init` creates `.env`, mode `0600`
- `git pull` which brings a changed `.env.enc`: `.env` is rewritten, because it had no changes
  of its own (it was what the old `.env.enc` said)
- a pull which doesn't change `.env.enc`: a local change of `.env` is left alone, silently
- a pull which changes `.env.enc` while `.env` has a local change: **`.env` is not
  overwritten**, a warning gives both ways out (`gitz encrypt .env` keeps yours,
  `gitz decrypt .env` takes the one from git); the second one is then checked

**git checkout (post-checkout):**

- an older commit and back: `.env` follows `.env.enc` both times
- a checkout of one file (`git checkout v2 -- .env.enc`): not followed, git gives the hook no
  commit to compare with; `gitz status` shows `DIFFERENT` then
