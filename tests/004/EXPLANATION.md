# Test 004: the guards inside git (the filter)

The filter of gitz is registered as `required`, for every file of the repository. This test
checks the rule "**a misconfigured gitz stops git, a listed file never goes into git plain**"
at the level which no flag of git can skip.

A repository `a` with two listed files, committed and pushed. Then, one after another:

| What is wrong | What has to happen |
|---|---|
| the key is not in the ssh-agent | `git add`, `git commit -a` and `git checkout` of a listed file fail with the `ssh-add` to run, `pre-commit` stops a commit with a listed file in it. A file which is not listed is not affected: add, commit and restore work (a failed restore would delete it). Nothing is staged, no commit is made, no encrypted file is written to the working directory |
| `GITZ_SSH_KEY` is not defined | `git add` of a listed file fails and names the variable, of any other file it works |
| `gitz.sh` is broken (a variable in the list, a directory on the list) | `git add` fails with the line and the reason. `gitz.sh` itself can still be staged: that is how it is repaired |
| the line of a file is deleted from `gitz.sh` by hand | the filter refuses to store that file plain (`git add`, `git commit -a`), the staged version stays encrypted |
| a listed file is renamed (`git mv`) | the new path is refused by the filter; the `pre-commit` hook (asked directly) stops because the old path is listed but gone; `git commit` makes no commit, whichever of the two guards git reaches first |

And the allowed ways:

- `gitz remove`: the file leaves the list. Only `gitz.sh` is changed (the staged version
  stays encrypted, `git status` shows the file as modified); after `git add` it is stored
  plain from that commit on
- `gitz add` of a file which git already has plain: the warning that the history keeps the
  plain version, `git status` shows it as modified, `git add` stages it encrypted
- a rename: `gitz add <new>` + `gitz remove <old>`
- a repository whose list is empty: git works without any key, gitz stays out of the way
