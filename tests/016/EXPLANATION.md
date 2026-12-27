# Test 016: GITZ_ENV, env files stored with encrypted values

`GITZ_ENV` in `gitz.sh` lists env files which git stores with only their **values** encrypted
(those whose variable name matches the mask, and `##` comments): names, comments and layout
stay readable. It is what [securenv](https://github.com/stopsopa/securenv) does, with the
password made by gitz from the key of `GITZ_SSH_KEY` in the ssh-agent.

It works like `GITZ_LIST`, through the same filter of git: the file is committed like any
other, plain in the working directory, `git add` encrypts, checkout decrypts. **No command of
gitz is run for it in this test**, only git.

One repository, two files (one with a space in its path).

- `git add` + `git commit`: the working file is not touched, git has nothing modified after it
- what git stores, compared line by line (base64 replaced with `<...>`): names, plain values,
  `#` comments, indentation and `export` as they were; a quoted value of 3 lines is one
  encrypted line; nothing of the secrets is readable
- deterministic: the same file staged again is the very same stored file
- one edited value + one new variable: `git diff` shows plain text, the stored file changes in
  exactly those lines
- `git checkout`: a removed file comes back plain, an older commit gives byte for byte the
  original file, and back
- the mask: no mask variable (`git add` is refused with the line to add, nothing plain is
  staged), a mask which matches its own variable, an invalid regular expression, a quote
  which is never closed
- `GITZ_MASK="MY_MASK"` in `gitz.sh` (a repository of its own): the mask comes from that
  variable instead of `ENCODEMASK`; a file without it is refused
- the key: not in the ssh-agent (which `ssh-add` to run), `GITZ_SSH_KEY` not defined: `git add`
  of such a file is refused; private key file / public key file / fingerprint give the same
  stored file
- another key can't decrypt: the checkout fails and says why
- the guards: the file staged plain around the filter (plumbing): `pre-commit` stops the
  commit and names the plain values, `gitz status` shows `PLAIN: ...` and fails;
  `git add --renormalize` repairs it; `gitz verify` finds nothing
- a pair of the first version of `GITZ_ENV` (`".env::.env.enc"`): `gitz.sh` is broken, the
  message says what to write instead, and git itself is stopped (like with a broken `GITZ_LIST`)
- a file of `GITZ_ENV` can't be put on `GITZ_LIST` too: `gitz add` refuses and puts `gitz.sh` back
