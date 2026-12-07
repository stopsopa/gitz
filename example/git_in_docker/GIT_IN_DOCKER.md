# git and gitz from a docker image, by hand

One image with `git`, `gitz` and an ssh-agent of its own ([Dockerfile](Dockerfile),
[entrypoint.sh](entrypoint.sh)), for a machine which has no ssh-agent and no gitz: the private
keys are mounted, the entrypoint loads them into the agent of the container and runs the
given command. Here it is tried from the first command: build it, two temporary keys, a
local "remote" repository, regular and encrypted files, push, a clone, a change in the clone,
and at the end a rekey to a third key.
Everything is created in `tmp/` next to this file (ignored by git) and can be deleted at any
moment.

**No ssh-agent and no gitz of the host is used**: every `git` and `gitz` command runs in a
container, the keys are only files which are mounted. The host only creates files and looks
at them (`echo`, `cat`).

Run all blocks **in one terminal**, top to bottom: they share the variables `T`, `KEY`,
`OTHER`, `DIR` and the function `dgit`. Needs docker and `ssh-keygen`.

## 0. Start clean

```sh
cd example/git_in_docker

# what the last try left
rm -rf tmp && mkdir tmp

# everything below uses absolute paths
T="$(pwd)/tmp"
```

## 1. The image

```sh
# the Dockerfile and entrypoint.sh of this directory. The second time: from the cache
docker build -t gitz-git .

# check: gitz v0.3.1
docker run --rm gitz-git gitz --version
```

## 2. Two keys and a short command

```sh
# two key pairs without a passphrase: tmp/key1 + tmp/key1.pub, tmp/key2 + tmp/key2.pub
ssh-keygen -q -t ed25519 -N "" -C "git-in-docker-key1" -f "${T}/key1"
ssh-keygen -q -t ed25519 -N "" -C "git-in-docker-key2" -f "${T}/key2"

# KEY:   the key gitz uses (mounted as /keys/gitz)
# OTHER: one more key for the agent of the container (mounted as /keys/other)
# DIR:   the directory below tmp/ the command runs in ("" = tmp/ itself)
KEY="${T}/key1"
OTHER="${T}/key2"
DIR=""

# every git / gitz command below goes through this: one container for one command.
#   /keys/gitz, /keys/other   both are loaded into the ssh-agent of the container
#   tmp/ -> /work             the command runs in /work/${DIR}
#   HOST_UID, HOST_GID        the files it creates belong to you, not to root
#   GIT_*                     who makes the commits: taken from the git config of the host
#                             (a host without it: write the values in, "Your Name", "you@example.com")
dgit() {
  docker run --rm \
    -v "${KEY}:/keys/gitz:ro" \
    -v "${OTHER}:/keys/other:ro" \
    -v "${T}:/work" -w "/work/${DIR}" \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    -e GIT_AUTHOR_NAME="$(git config user.name)" -e GIT_AUTHOR_EMAIL="$(git config user.email)" \
    -e GIT_COMMITTER_NAME="$(git config user.name)" -e GIT_COMMITTER_EMAIL="$(git config user.email)" \
    gitz-git "${@}"
}

# check: two lines, "git-in-docker-key1" and "git-in-docker-key2": the agent of the container has both
dgit ssh-add -l
```

## 3. A remote and a repository

```sh
# the "remote": a normal (not bare) repository in a local directory instead of GitHub,
# so its files can be looked at directly
dgit git init -q -b main remote

# a push into it updates its files too (by default git refuses a push to a checked out branch)
dgit git -C remote config receive.denyCurrentBranch updateInstead

# the working repository "a"
dgit git init -q -b main a

# from now on the commands run in tmp/a
DIR="a"

# its origin: the path as the container sees it (tmp/ is /work there)
dgit git remote add origin /work/remote
```

## 4. Regular files, encrypted files, push

```sh
# a regular file and two files to encrypt, created on the host
echo "a regular file" > "${T}/a/README.md"
printf 'USER=admin\nPASSWORD=hunter2\n' > "${T}/a/.env"
echo "token-12345" > "${T}/a/token.txt"

# on the list (gitz.sh). In a new repository this also does "gitz init". Nothing is staged
dgit gitz add .env token.txt

# plain git from here: the listed files are encrypted at "git add"
dgit git add .
dgit git commit -q -m "first commit"
dgit git push -q -u origin main
```

Look at both sides:

```sh
# here: plain
cat "${T}/a/.env"

# in the remote (no gitz there, the files are as git stores them): the regular file as it is ...
ls -la "${T}/remote"
cat "${T}/remote/README.md"

# ... the listed files encrypted. Line 2 (#slot ...) has the fingerprint of key1
cat "${T}/remote/.env"
cat "${T}/remote/token.txt"

# the fingerprint of key1, to compare
ssh-keygen -lf "${T}/key1.pub"

# every listed file: staged / last commit / remote, all "encrypted [fingerprint of key1]"
dgit gitz status
```

## 5. A clone

```sh
# in tmp/: the clone is created as tmp/b
DIR=""
dgit git clone -q /work/remote b

# a fresh clone has no filter yet: the file is as it is stored, "#ssenc1 lines ..."
head -n 1 "${T}/b/.env"

# once in every clone. Prints: decrypted: .env, token.txt
DIR="b"
dgit gitz init

# plain
cat "${T}/b/README.md" "${T}/b/.env" "${T}/b/token.txt"
```

## 6. A change in the clone, back to the first repository

```sh
# one more line in an encrypted file of "b"
echo "PORT=8080" >> "${T}/b/.env"

dgit git commit -q -a -m "port"
dgit git push -q

# in the remote: one more encrypted line at the end, the other lines did not change
cat "${T}/remote/.env"

# "a" pulls. Prints: gitz: decrypted: .env
DIR="a"
dgit git pull -q

# plain, with PORT=8080
cat "${T}/a/.env"
```

## 7. Another key can't open it

```sh
# gitz now gets key2: the files are encrypted for key1
KEY="${T}/key2"

DIR=""
dgit git clone -q /work/remote c

# "can't be opened with this key: it is encrypted for [key1], GITZ_SSH_KEY is [key2]"
DIR="c"
dgit gitz init

# still as it is stored: #ssenc1 lines ...
head -n 1 "${T}/c/.env"
```

## 8. Rekey: a third key

`gitz rekey` needs **both keys in the agent**: the current one to open the files, the new one
to close them. Here that means both mounted: the current one as `/keys/gitz`, the new one as
`/keys/other`.

```sh
# the third key pair: tmp/key3 + tmp/key3.pub
ssh-keygen -q -t ed25519 -N "" -C "git-in-docker-key3" -f "${T}/key3"

# key1 (the one the files are encrypted for) is the key of gitz again, key3 comes next to it
KEY="${T}/key1"
OTHER="${T}/key3"
DIR="a"

# check: "git-in-docker-key1" and "git-in-docker-key3"
dgit ssh-add -l

# the two fingerprints, to compare with what "gitz status" shows
ssh-keygen -lf "${T}/key1.pub"
ssh-keygen -lf "${T}/key3.pub"

# before: every listed file "encrypted [fingerprint of key1]" on every level
dgit gitz status
```

The rekey, then in this order: after it git can't read the staged files with the old key.

```sh
# every listed file encrypted again for key3 and staged. The new key by its path in the container
dgit gitz rekey /keys/other

# from now on key3 is the key of gitz (gitz printed: export GITZ_SSH_KEY="/keys/other".
# Here the same is done by mounting key3 as /keys/gitz). key1 is not mounted any more
KEY="${T}/key3"
OTHER="${T}/key2"

# a new file, encrypted with key3 from the start
echo "new-secret" > "${T}/a/new.txt"
dgit gitz add new.txt

dgit git add .
dgit git commit -q -m "rekey to key3, new.txt"
dgit git push -q
```

After:

```sh
# every listed file, also new.txt: "encrypted [fingerprint of key3]" on every level
dgit gitz status

# the same in the remote: line 2 (#slot ...) has the fingerprint of key3
cat "${T}/remote/.env"
cat "${T}/remote/token.txt"
cat "${T}/remote/new.txt"
```

A fresh clone, with key3 only:

```sh
DIR=""
dgit git clone -q /work/remote d

# prints: decrypted: .env, token.txt, new.txt
DIR="d"
dgit gitz init

# the regular file, the two old files and the new one: all plain
cat "${T}/d/README.md" "${T}/d/.env" "${T}/d/token.txt" "${T}/d/new.txt"
```

**The clones made before the rekey.** With gitz `v0.3.1` a clone whose files were already
decrypted (`b`) can't `git pull` the rekeyed commit, with the new key, the old one, or both in
the agent (`the stored version can't be opened with this key`): clone again, as above. A clone
whose files were never decrypted (`c` of step 7) pulls and decrypts with key3:

```sh
# prints: gitz: decrypted: .env, new.txt, token.txt
DIR="c"
dgit git pull -q

# plain now
cat "${T}/c/.env"
```

## 9. Clean up

```sh
cd "${T}/.."

rm -rf tmp
unset -f dgit

# the image too (leave it out to keep it: the next try then needs no build)
docker rmi gitz-git
```

Nothing else is left: the keys were never in an ssh-agent of the host, and every container
was removed when its command ended (`--rm`).

Next, the same image with your own keys and a repository on GitHub, and what can go wrong:
[DOCKER_GIT.md](DOCKER_GIT.md).
