# git and gitz from a docker image, by hand

One image with `git`, `gitz` and an ssh-agent of its own ([Dockerfile](Dockerfile),
[entrypoint.sh](entrypoint.sh)), for a machine which has no ssh-agent and no gitz: the private
keys are mounted, the entrypoint loads them into the agent of the container and runs the
given command. Here it is tried from the first command: build it, two temporary keys, a
local "remote" repository, regular and encrypted files, push, a clone, a change in the clone.
Everything is created in `tmp/` next to this file (ignored by git) and can be deleted at any
moment.

**No ssh-agent and no gitz of the host is used**: every `git` and `gitz` command runs in a
container, the keys are only files which are mounted. The host only creates files and looks
at them (`echo`, `cat`).

Run all blocks **in one terminal**, top to bottom: they share the variables `T`, `KEY`, `DIR`
and the function `dgit`. Needs docker and `ssh-keygen`.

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

# KEY: the key gitz uses (mounted as /keys/gitz)
# DIR: the directory below tmp/ the command runs in ("" = tmp/ itself)
KEY="${T}/key1"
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
    -v "${T}/key2:/keys/other:ro" \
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

## 8. Clean up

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
