# Test 017: GITZ_ENV in a team: clone, pull, merge, status, rekey

A file of `GITZ_ENV` is an ordinary committed file whose values git stores encrypted. This
test follows it between clones and through a change of the key. Repository `a` also has one
file on `GITZ_LIST`, to see both side by side. Between the clones only git commands are used.

- on the remote: `.env` itself, readable but for its values; the file of `GITZ_LIST` encrypted
  as a whole
- `gitz status`: the file on four levels (working directory `plain`, staged / last commit /
  remote `values encrypted`), exit code 0
- a clone `b`: before `gitz init` the working file is the stored one (status:
  `ENCRYPTED VALUES, not decrypted here -> gitz init`); `gitz init` decrypts it in place and
  it is exactly the `.env` of `a` (the same key gives the same password, nothing about it is
  stored anywhere); git sees nothing modified
- `b` edits `.env`, `git commit -a`, `git push`; `a` pulls and has the new value
- merge: `a` and `b` change different values (a few lines apart, neighbouring lines are a
  conflict for git in any file): `git pull` merges the stored files, `b` has both changes,
  all values are stored encrypted
- `gitz rekey <key2>`: the file of `GITZ_LIST` and the values of `.env` are staged for the new
  key, the working directory is not touched. A second `gitz rekey`: both skipped as already
  done. With the new key in `GITZ_SSH_KEY`: commit, push, nothing modified, status fine
- a new clone after the rekey: the old key opens nothing, the new key opens everything (a new
  clone, not a pull into `b`: see the comment in the test)
- `gitz verify` without any key and without an agent: the stored values are recognized as
  encrypted by their content
