# gitz by hand: the main paths

Everything here happens in the throwaway directory `example/tmp/` (ignored by git): two ssh
keys, a bare repository playing the remote, and two clones. Each step: the command, then how
to check it and what to expect.

The same guide as one script, with a check after every command:
[auto.sh](auto.sh) (`/bin/bash example/auto.sh`, 31 steps).

**Your own ssh-agent is used.** The guide loads two keys into it (`gitz-example-key`,
`gitz-example-key2`) and takes them out at the end. Your other keys are not touched.

Needs: the compiled binary (`/bin/bash compile.sh`), git, `ssh-keygen`, `ssh-add`, an
ssh-agent in the terminal (`echo "${SSH_AUTH_SOCK}"`).

An encrypted file is recognized by its first lines: `#ssenc1 lines ...` (text) or
`#ssenc1 blob ...` (binary), then `#slot ssh ssh-ed25519 <fingerprint> ...`: the key which
opens it.

## 1. State 0: keys, a remote, a repository

From the root of this repository:

```sh
ROOT="$(pwd)"

# git starts gitz by its name: it has to be in PATH
export PATH="$(dirname "$(ls "${ROOT}"/bin/*/gitz)"):${PATH}"
# the template of gitz.sh from this checkout (without it: downloaded from GitHub)
export GITZ_TEMPLATE="${ROOT}/gitz.template.sh"

rm -rf example/tmp && mkdir -p example/tmp/keys && cd example/tmp

ssh-keygen -q -t ed25519 -N "" -C "gitz-example-key"  -f keys/key
ssh-keygen -q -t ed25519 -N "" -C "gitz-example-key2" -f keys/key2

KEY="$(ssh-keygen -lf keys/key.pub | cut -d " " -f 2)"
KEY2="$(ssh-keygen -lf keys/key2.pub | cut -d " " -f 2)"
echo "KEY=${KEY}"; echo "KEY2=${KEY2}"

# which key gitz encrypts with
export GITZ_SSH_KEY="$(pwd)/keys/key.pub"

git init -q --bare -b main remote.git
git init -q -b main a
(cd a && git remote add origin ../remote.git && echo "a project" > README.md && git add README.md && git commit -q -m "first commit")

printf 'USER=admin\nPASSWORD=hunter2\nHOST=example.com\n' > a/.env
mkdir -p a/secrets
printf 'token-12345\n' > a/secrets/token.txt
head -c 300 /dev/urandom > a/secrets/cert.bin
```

Everything below is run from `example/tmp`.

## 2. gitz init

```sh
gitz --version
(cd a && gitz init)
```

Expect `created gitz.sh ...`, `gitz is ready in this repository.` Check what it wrote, all of
it inside `a/.git` except the list:

```sh
cat a/gitz.sh                                     # the list, empty:  GITZ_LIST=( )
git -C a config --local --get-regexp 'gitz'       # filter.gitz.*, diff.gitz.*, merge.gitz.*
cat a/.git/info/attributes                        # * filter=gitz
ls a/.git/hooks | grep -v sample                  # pre-commit, pre-push, post-checkout, post-merge
```

## 3. The key: what happens without it, then ssh-add

The key is not loaded yet:

```sh
(cd a && gitz add .env)
```

Expect an error: the key `has to be loaded in the ssh-agent`, with the `ssh-add` to run.
`a/gitz.sh` is unchanged.

```sh
ssh-add keys/key
ssh-add -l                                        # expect: the line with ${KEY}
```

## 4. gitz add, git add, commit

```sh
(cd a && gitz add .env secrets)
```

Expect `added to gitz.sh:` for `.env`, `secrets/cert.bin`, `secrets/token.txt` (a directory
becomes one line for each file), and `nothing was staged`: only `gitz.sh` was changed.

```sh
cat a/gitz.sh                                     # three lines in the list
git -C a diff --cached --name-only                # nothing: what is staged is your decision

(cd a && git add gitz.sh .env secrets)            # git encrypts the listed files on the way in
git -C a cat-file blob :.env                      # staged: #ssenc1 lines ..., #slot ... ${KEY} ..., tokens
git -C a cat-file blob :secrets/cert.bin | head -n 1      # #ssenc1 blob ...

(cd a && git commit -m "secrets")                 # expect: gitz: committed encrypted: ...
cat a/.env                                        # still plain
```

## 5. git push: without the key, then with it

```sh
ssh-add -d keys/key.pub
(cd a && git push -u origin main)
```

Expect: `gitz pre-push: the key of gitz doesn't work`, the `ssh-add` to run,
`the push is stopped, nothing was sent`. The remote is still empty:
`git -C remote.git for-each-ref` prints nothing.

```sh
ssh-add keys/key
(cd a && git push -u origin main)                 # expect: gitz: pushed encrypted: ...
```

The other end:

```sh
git -C remote.git cat-file blob main:.env         # encrypted, the #slot line names ${KEY}
git -C remote.git cat-file blob main:.env | grep -c PASSWORD     # 0
git -C remote.git cat-file blob main:README.md    # a project   (not listed: plain)

(cd a && gitz status)                             # every line ok, each stored version: encrypted [${KEY}]
```

## 6. Every day: an edit of one line

```sh
git -C remote.git cat-file blob main:.env | grep -v '^#' > before

printf 'USER=admin\nPASSWORD=correct-horse\nHOST=example.com\n' > a/.env
(cd a && git diff)                                # plain:  -PASSWORD=hunter2  +PASSWORD=correct-horse
(cd a && git commit -a -m "new password" && git push)

git -C remote.git cat-file blob main:.env | grep -v '^#' > after
diff before after                                 # one line removed, one added: only the edited line changed
```

## 7. A second clone

```sh
git clone -q remote.git b
head -n 2 b/.env                                  # #ssenc1 lines ...  : encrypted, gitz init was not run here
(cd b && gitz status)                             # FAIL filters ...  ->  gitz init      (exit code 1)

(cd b && gitz init)                               # expect: decrypted: .env, secrets/cert.bin, secrets/token.txt
diff a/.env b/.env && cmp a/secrets/cert.bin b/secrets/cert.bin && echo "the same plain files"
(cd b && git status --short)                      # nothing
```

Back and forth:

```sh
printf 'USER=admin\nPASSWORD=correct-horse\nHOST=example.com\nPORT=5432\n' > b/.env
(cd b && git commit -a -m "port" && git push)
(cd a && git pull)                                # expect: gitz: decrypted: .env
tail -n 1 a/.env                                  # PORT=5432
```

## 8. The guards

A line deleted from the list by hand must not turn a stored secret into plain text:

```sh
cp a/gitz.sh gitz.sh.backup
grep -v 'secrets/token.txt' gitz.sh.backup > a/gitz.sh
printf 'token-67890\n' > a/secrets/token.txt
(cd a && git add secrets/token.txt)
```

Expect: `>secrets/token.txt< is stored encrypted, but it is not on the list of gitz.sh:
refusing to store it plain`, with the two ways out (`gitz add`, `gitz remove`).

```sh
cp gitz.sh.backup a/gitz.sh
(cd a && git add secrets/token.txt && git commit -m "new token" && git push)
```

A plain version staged around the filter is stopped by the hook:

```sh
(cd a && git update-index --cacheinfo "100644,$(printf 'PASSWORD=plain\n' | git hash-object -w --stdin),.env" && git commit -m "plain")
```

Expect: `gitz pre-commit: this commit: >.env< is on the list of gitz.sh but it is stored
PLAIN`, `the commit is stopped`. The repair:

```sh
(cd a && git add --renormalize -- .env && git status --short)     # nothing: back to the committed version
(cd a && gitz verify)                             # gitz verify: ok, ...
```

## 9. Rekey: another key

Before:

```sh
(cd a && gitz status)
```

Every stored version shows `encrypted [${KEY}]`. The last line of the output is a command:
run it, it prints the same fingerprint (`ssh-keygen -lf ".../keys/key.pub" | cut -d " " -f 2`).

```sh
ssh-add keys/key2
(cd a && gitz rekey "$(pwd)/../keys/key2.pub")
```

Expect `rekeyed, staged:` for the three files, `old key: ${KEY}`, `new key: ${KEY2}`, and
what to do next. The staged versions are for the new key, git can't read them with the old
one any more:

```sh
(cd a && git status --short)                      # stopped: ... GITZ_SSH_KEY has to name the new key

export GITZ_SSH_KEY="$(pwd)/keys/key2.pub"
(cd a && git commit -m "gitz rekey" && git push)
```

After:

```sh
(cd a && gitz status)                             # every stored version: encrypted [${KEY2}]
ssh-keygen -lf keys/key2.pub | cut -d " " -f 2    # the same fingerprint
git -C remote.git cat-file blob main:.env | grep '^#slot'       # ... ${KEY2} ...
```

The other clone, first with the old key, then with the new one:

```sh
(cd b && GITZ_SSH_KEY="$(pwd)/../keys/key.pub" git pull)    # stopped: can't be opened with this key: it is encrypted for [${KEY2}]
(cd b && git reset --hard origin/main)                      # with the new key: finishes the pull
diff a/.env b/.env && echo "the same plain file"
```

What a rekey doesn't do: the commits made before it are still in the history and still open
with the old key. After a leak the secrets in the files have to be changed too.

The whole history of the remote, checked without any key (what a CI job does,
[gitz-verify.yml](gitz-verify.yml)):

```sh
(cd a && SSH_AUTH_SOCK= GITZ_SSH_KEY= gitz verify "$(git rev-list --max-parents=0 origin/main)..origin/main")
```

## 10. The end: the keys out of the agent

```sh
ssh-add -d keys/key.pub
ssh-add -d keys/key2.pub
ssh-add -l                                        # the two example keys are not listed
cd ../..
```

`example/tmp` can stay (to look at) or go: `rm -rf example/tmp`.
