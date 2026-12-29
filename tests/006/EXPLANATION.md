# Test 006: rekey

Two keys: `key1` (in use) and `key2` (the new one). Repository `a` stores a text file and a
binary file encrypted for `key1` and has pushed them to `remote.git`. It also has `app.env` in `GITZ_ENV`:
only the values of the `SECRET_` names are encrypted. A rekey encrypts each of those values anew
and leaves the other lines as they were.

`remote.git` is not bare here: after the test `tmp/remote.git/.env` and
`tmp/remote.git/secrets/cert.bin` can be opened to see what the other end has (encrypted).

The test follows what a person does when a key has to be replaced:

1. **Before**: `gitz status` shows the same fingerprint next to every stored version. It is
   compared with `ssh-keygen -lf keys/key1.pub | cut -d " " -f 2`, and with the result of the
   `ssh-keygen` line which `gitz status` prints at its end.
2. `gitz rekey` without the new key in the agent fails and changes nothing (both keys are
   needed: the old one opens, the new one makes its key line).
3. **`gitz rekey keys/key2.pub`**: the staged versions are for `key2`, the last commit still
   for `key1`, the working directory is not touched.
4. With `GITZ_SSH_KEY` still naming `key1`, git stops with the reason and the hint.
   After `export GITZ_SSH_KEY=keys/key2.pub`: commit, push, clean.
5. **After**: the same comparison as in 1, now everything (also the remote) shows `key2`.
   No stored line of `.env` is the same as before: a rekey makes a new data key.
6. Who can read what: a clone with the old key can't decrypt, a clone with the new key can.
   The commit made before the rekey still opens with the old key: a rekey protects only
   what comes after it.
7. **`--rewrap-only`** (back to `key1`): only the `#slot` line changes, the body of the
   stored file stays byte for byte.
