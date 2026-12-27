# Test 017: GITZ_ENV in a team: clone, edit, status, rekey

The encrypted file of a `GITZ_ENV` pair is an ordinary committed file, the plain one is in
`.gitignore`. This test follows it between two clones and through a change of the key.
Repository `a` also has one file on `GITZ_LIST`, to see both mechanisms side by side.

- on the remote: `.env.enc` readable but for its values, no `.env`; the file of `GITZ_LIST`
  encrypted as a whole
- `gitz status` lists the pair and says `in sync`
- a clone `b`: `gitz init` gives exactly the `.env` of `a` (the same key gives the same
  password, nothing about it is stored anywhere). With `.env` removed status says
  `.env is missing -> gitz decrypt`, and `gitz decrypt` brings it back
- `b` edits `.env`: status says `DIFFERENT` and still exits with 0; `gitz encrypt`, an ordinary
  `git commit` + `git push` of `.env.enc`
- `a` pulls: the pull itself decrypts the new `.env.enc` into `.env` (the automatic part is the
  subject of `tests/018`)
- status without `GITZ_SSH_KEY`: the pair is listed, `not compared`
- `gitz rekey <key2>`: the file of `GITZ_LIST` and `.env.enc` are both rewritten for the new
  key and staged; the plain `.env` is not touched. Then the old key can't decrypt (and the
  failed decrypt destroys nothing), the new key gives exactly the same `.env`
- `gitz rekey` a second time: both skipped as already done
- after commit and push a new clone opens everything with the new key (a new clone, not a
  pull into `b`: see the comment in the test)
- a repository with pairs only (nothing on `GITZ_LIST`, `GITZ_MASK` set, one pair whose files
  don't exist): `gitz rekey` works on the pairs alone; a file git doesn't track is written
  and not staged
