# gitz rekey by hand

A temporary key, a local "remote" repository, regular and encrypted files, a clone, then a
second key, `gitz rekey`, and another clone. Everything is created in `tmp/` next to this
file (ignored by git) and can be deleted at any moment.

Run all blocks **in one terminal**, top to bottom: they share the variable `T`, the exported
`GITZ_SSH_KEY` and the current directory. Needs `gitz` in `PATH` and an ssh-agent
(`echo "${SSH_AUTH_SOCK}"`). Your own keys in the agent are not touched.

## 0. Start clean

```sh
cd example/rekey

# the keys of the last try out of the agent (an error here = there was no last try)
ssh-add -d tmp/key1
ssh-add -d tmp/key2

rm -rf tmp && mkdir tmp

# everything below uses absolute paths
T="$(pwd)/tmp"

# only for this terminal: no event command of yours after "gitz add"
unset GITZ_EVENT_ADD
```

## 1. The first key

```sh
# a key pair without a passphrase: tmp/key1 (private), tmp/key1.pub (public)
ssh-keygen -q -t ed25519 -N "" -C "rekey-example-key1" -f "${T}/key1"

# into the ssh-agent: gitz never reads the private key, it asks the agent
ssh-add "${T}/key1"

# check: a line with "rekey-example-key1". Its SHA256:... is the fingerprint of key1
ssh-add -l

# which key of the agent gitz uses (only in this terminal)
export GITZ_SSH_KEY="${T}/key1"
```

## 2. A remote and a repository

```sh
# the "remote": a normal (not bare) repository in a local directory instead of GitHub,
# so its files can be looked at directly
git init -q -b main "${T}/remote"

# a push into it updates its files too (by default git refuses a push to a checked out branch)
git -C "${T}/remote" config receive.denyCurrentBranch updateInstead

# the working repository "a", with that directory as its origin
git init -q -b main "${T}/a"
cd "${T}/a"
git remote add origin "${T}/remote"
```

## 3. Regular files, encrypted files, push

```sh
# a regular file
echo "a regular file" > README.md

# two files to encrypt
printf 'USER=admin\nPASSWORD=hunter2\n' > .env
echo "token-12345" > token.txt

# on the list (gitz.sh). In a new repository this also does "gitz init". Nothing is staged
gitz add .env token.txt

# plain git from here: the listed files are encrypted at "git add"
git add .
git commit -q -m "first commit"
git push -q -u origin main
```

Look at both sides:

```sh
# here: plain
cat .env

# in the remote (no gitz there, the files are as git stores them): the regular file as it is ...
ls -la "${T}/remote"
cat "${T}/remote/README.md"

# ... the listed files encrypted. Line 2 (#slot ...) has the fingerprint of key1
cat "${T}/remote/.env"
cat "${T}/remote/token.txt"
```

## 4. A clone

```sh
git clone -q "${T}/remote" "${T}/b"
cd "${T}/b"

# a fresh clone has no filter yet: the file is as it is stored, "#ssenc1 lines ..."
head -n 1 .env

# once in every clone. Prints: decrypted: .env, token.txt
gitz init

# plain
cat README.md .env token.txt
```

## 5. The second key

```sh
ssh-keygen -q -t ed25519 -N "" -C "rekey-example-key2" -f "${T}/key2"

# both keys are in the agent now: rekey needs the old one to open, the new one to close
ssh-add "${T}/key2"

# the two fingerprints, to compare with what "gitz status" shows
ssh-keygen -lf "${T}/key1.pub"
ssh-keygen -lf "${T}/key2.pub"
```

## 6. Before the rekey

```sh
cd "${T}/a"

# every listed file: staged / last commit / remote, all "encrypted [fingerprint of key1]"
gitz status
```

## 7. Rekey, a new encrypted file, push

In this order: after `gitz rekey` git can't read the staged files with the old key.

```sh
# every listed file encrypted again for key2 and staged
gitz rekey "${T}/key2"

# from now on gitz uses key2
export GITZ_SSH_KEY="${T}/key2"

# a new file, encrypted with key2 from the start
echo "new-secret" > new.txt
gitz add new.txt

git add .
git commit -q -m "rekey to key2, new.txt"
git push -q

# key1 is not needed any more: only this one key out of the agent
ssh-add -d "${T}/key1"

# check: "rekey-example-key2" is there, "rekey-example-key1" is not
ssh-add -l
```

## 8. After the rekey

```sh
# every listed file, also new.txt: "encrypted [fingerprint of key2]" on every level
gitz status

# the same in the remote: line 2 (#slot ...) has the fingerprint of key2
cat "${T}/remote/.env"
cat "${T}/remote/token.txt"
cat "${T}/remote/new.txt"
```

## 9. Another clone, only key2 in the agent

```sh
git clone -q "${T}/remote" "${T}/c"
cd "${T}/c"

# prints: decrypted: .env, token.txt, new.txt
gitz init

# the regular file, the two old files and the new one: all plain
cat README.md .env token.txt new.txt
```

## 10. Clean up

```sh
cd "${T}/.."

ssh-add -d tmp/key2
rm -rf tmp
```

`GITZ_SSH_KEY` of this terminal still names `tmp/key2`: close the terminal (a new one has
your own value again).
