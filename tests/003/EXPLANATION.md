# Test 003: two clones and the remote

Three real repositories in `tmp/`: `a`, the bare `remote.git`, and `b` which is a
`git clone` of the remote. `a` lists a text file and a binary file (70000 bytes, more than
one chunk of the blob mode) and pushes them.

1. **`b` before `gitz init`**: the listed files are in its working directory as they are
   stored, encrypted. `gitz status` exits with 1 and says `gitz init`.
2. **`gitz init` in `b` without the key in the agent**: the clone is set up, the files stay
   encrypted, the exit code is 1 and the message says to run it again.
3. **`gitz init` with the key**: the files are decrypted (the binary one byte for byte the
   same as in `a`), `git status` is clean.
4. **`a` -> remote -> `b`**: an edit and a new listed file pushed from `a`; `git pull` in `b`
   prints `gitz: decrypted: ...` and the files are plain.
5. **`b` -> remote -> `a`**: the other direction. After it the remote stores every listed
   file encrypted, and `a`, the remote and `b` store the very same blob.
6. **`git pull` without the key in the agent**: git fails in the smudge filter with the
   `ssh-add` command to run, the plain file is not updated. With the key loaded again,
   `git reset --hard origin/main` finishes what the pull started.
