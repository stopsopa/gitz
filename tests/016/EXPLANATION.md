# Test 016: GITZ_ENV, `gitz encrypt` and `gitz decrypt`

`GITZ_ENV` in `gitz.sh` lists pairs `"plain file::encrypted file"`. `gitz encrypt` writes the
encrypted file from the plain one, `gitz decrypt` the other way. Only the **values** are
encrypted (those whose variable name matches the mask, and `##` comments): it is what
[securenv](https://github.com/stopsopa/securenv) does, with the password made by gitz from
the key of `GITZ_SSH_KEY` in the ssh-agent.

One repository, two pairs (one with a space in its path and an encrypted file in a directory
which doesn't exist yet).

- `GITZ_ENV` of `gitz.sh` is empty (as the template gives it): an error which shows what to write there
- `gitz encrypt`: every pair. The encrypted file is compared line by line (base64 replaced
  with `<...>`): names, plain values, `#` comments, indentation and `export` are as they were;
  a quoted value of 3 lines is one encrypted line; nothing of the secrets is readable
- encrypting again gives the same bytes and says `not changed` (deterministic)
- `gitz decrypt` after removing the plain files: they come back byte for byte, mode `0600`
- one edited value + one new variable: exactly those lines of the encrypted file change
- files as arguments: relative to the current directory, the plain or the encrypted file of a
  pair; the other pair is not touched; a pair named twice is done once; a file of no pair and
  an option are errors
- all or nothing: one plain file missing, and the other pair is not written either
- the mask: no mask variable (the error shows the line to add; the environment is the
  fallback), a mask which matches its own variable (refused: decrypt would silently do
  nothing), an invalid regular expression, a quote which is never closed
- `GITZ_MASK="MY_MASK"` in `gitz.sh`: the mask comes from that variable instead of `ENCODEMASK`
- the key: `GITZ_SSH_KEY` not defined, the key not in the ssh-agent (which `ssh-add` to run,
  nothing written); private key file / public key file / fingerprint give the same file
- another key can't decrypt and encrypts to another file
- an element which is not a pair: `gitz.sh` is broken, said by every command, and git itself
  is stopped (like with a broken `GITZ_LIST`)
- the plain file staged in git: a warning with the way out; none when it is also on
  `GITZ_LIST` (stored encrypted as a whole)
