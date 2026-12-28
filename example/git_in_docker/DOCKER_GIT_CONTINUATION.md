# gitz-git with your own keys and repositories

The continuation of [GIT_IN_DOCKER.md](GIT_IN_DOCKER.md). There: the image
([Dockerfile](Dockerfile), [entrypoint.sh](entrypoint.sh)) is built and tried with temporary
keys and a local remote, in `tmp/`. Here: what is different when the same image is used for
real, with your keys and a repository on GitHub, and everything the walkthrough doesn't show.

Needs the image `gitz-git` of the walkthrough (its step 1; skip the `docker rmi` of its last
step, or build again):

```sh
cd example/git_in_docker
docker build -t gitz-git .
```

1. [The keys](#1-the-keys)
2. [dgit for every day](#2-dgit-for-every-day)
3. [A real repository](#3-a-real-repository)
4. [Known hosts](#4-known-hosts)
5. [Things to know](#5-things-to-know)
6. [What can go wrong](#6-what-can-go-wrong)

## 1. The keys

In the walkthrough two temporary keys are mounted as `/keys/gitz` and `/keys/other`. The
rules behind it:

| In the container | What |
|---|---|
| `/keys/` | **every file here which is not `*.pub` is a private key and is loaded into the ssh-agent.** Mount as many as you need, under any names |
| `/keys/gitz` | the key **gitz** encrypts and decrypts with (`GITZ_SSH_KEY="/keys/gitz"` is set in the image). Another name or a fingerprint: `-e GITZ_SSH_KEY=...` |
| `/keys/<name>.pub` | optional. gitz reads the public part from the private key file when there is no `.pub` next to it, and the agent needs only the private one |

- **keys without a passphrase**: nothing can ask for one in a container which runs one
  command. A copy without one, only for this:
  `cp key key-nopass && ssh-keygen -p -f key-nopass`
- one key for both jobs (gitz and git over ssh): mount it once, as `/keys/gitz`
- a whole directory of keys instead of file by file: `-v "/path/to/keys:/keys:ro"`. Then
  **every** file in it which is not `*.pub` has to be a private key, and gitz has to be told
  which one: `-e GITZ_SSH_KEY="/keys/<name>"`
- only git over ssh, no gitz: any names, `/keys/gitz` is not needed
- a public repository over https needs no key at all
- git over ssh offers the keys of the agent to the server one by one, the order doesn't matter

## 2. dgit for every day

The `dgit` of the walkthrough is tied to `tmp/`. The one for `~/.bashrc` / `~/.zshrc` mounts
the directory you are in (with your paths; the name and the email of the commits are taken
from the git config of the host):

```sh
dgit() {
  docker run --rm -it \
    -v "${HOME}/.ssh/gitz:/keys/gitz:ro" \
    -v "${HOME}/.ssh/id_ed25519:/keys/github:ro" \
    -v "$(pwd):/work" \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    -e GIT_AUTHOR_NAME="$(git config user.name)" -e GIT_AUTHOR_EMAIL="$(git config user.email)" \
    -e GIT_COMMITTER_NAME="$(git config user.name)" -e GIT_COMMITTER_EMAIL="$(git config user.email)" \
    gitz-git "${@}"
}
```

- `-it`: so that a command can ask something and has colors. Leave it out in scripts
- `$(pwd):/work`: the command runs in the current directory of the host. **Run it from the
  root of the repository**: git has to find `.git` in what is mounted. In a subdirectory:
  mount the root and add `-w /work/<subdirectory>`
- the name and the email of a commit: the container has no `~/.gitconfig` of yours, so the
  four variables carry them in, read from the host at every call (`git config user.name`,
  `git config user.email`). A host where they are not set: write the values in instead of
  the `$(...)`, or set them once for a repository (stored in its `.git/config`, which is
  mounted): `dgit git config user.name "Your Name"`, `dgit git config user.email "you@example.com"`

```sh
# check: the keys the agent of the container got
dgit ssh-add -l
```

## 3. A real repository

```sh
# in the directory where the clone should be created
dgit git clone git@github.com:you/project.git
cd project

head -n 1 .env                # #ssenc1 lines ...: as it is stored
dgit gitz init                # decrypted: .env, ...
head -n 1 .env                # plain

# every day
dgit git status
dgit gitz add secrets/token.txt
dgit git add .
dgit git commit -m "token"
dgit git push
dgit git pull
dgit gitz status
```

Not run for this page: a real clone and push over ssh with a key GitHub knows. What was run:
all of the above against a local remote ([GIT_IN_DOCKER.md](GIT_IN_DOCKER.md)), and the ssh
connection to GitHub up to its answer for a key it doesn't know
(`Permission denied (publickey)`).

## 4. Known hosts

The image accepts the key of a host it meets for the first time
(`StrictHostKeyChecking accept-new` in its ssh config), and every container starts with an
empty list: **in fact the server is never verified.** To verify it, mount a list you trust and
switch the checking on, two more lines in `dgit`:

```sh
    -v "${HOME}/.ssh/known_hosts:/etc/ssh/ssh_known_hosts:ro" \
    -e GIT_SSH_COMMAND="ssh -o StrictHostKeyChecking=yes" \
```

The keys of GitHub to put into such a file:
https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints

## 5. Things to know

- **After `gitz init` the repository needs gitz for every git command.** The filter is
  written into `.git/config` as `required`. A git of the host without gitz in `PATH` then
  fails in that directory (`gitz: command not found`): use `dgit` for everything there.
- **Who owns the files (Linux).** Without `HOST_UID` / `HOST_GID` the command runs as root,
  and on a Linux host a clone made by it belongs to root. Docker Desktop (macOS, Windows)
  maps the files to your user anyway; the two variables do no harm there.
- **No editor in the image**: `git commit -m "..."`, not a bare `git commit`.
- **Who can read the keys.** Everybody who can run docker on that machine and read the key
  files. The keys are never written into a container or into the image: they are read once
  into the memory of the agent, which is gone when the command ends.
- **Another version of gitz.** In the [Dockerfile](Dockerfile) the version is in the url and
  the hash belongs to that one file: change both together, from the page of the
  [release](https://github.com/stopsopaorg/gitz/releases). The base image has to have glibc 2.39
  or newer (debian 13, ubuntu 24.04): the binary of `v0.3.1` doesn't start in debian 12.
- **Another architecture** than the one of the machine:
  `docker build --platform linux/amd64 -t gitz-git .`
- An image for your own application, which decodes at its start instead of running one
  command: [DOCKER.md](../../DOCKER.md).

## 6. What can go wrong

| Message | Reason |
|---|---|
| `entrypoint.sh error: ssh-add failed for >/keys/...<` with `Enter passphrase for (stdin):` | the key has a passphrase: [1](#1-the-keys) |
| the same with `error in libcrypto` | a file in `/keys` which is not a private key and doesn't end with `.pub`. Or the path on the host doesn't exist: docker then creates an empty **directory** there |
| `GITZ_SSH_KEY=>/keys/gitz< is not a key file which can be read: No such file or directory` | no key was mounted as `/keys/gitz`, and `GITZ_SSH_KEY` doesn't name another one |
| `can't be opened with this key: it is encrypted for [SHA256:...], GITZ_SSH_KEY is SHA256:...` | the key mounted as `/keys/gitz` is not the one the files are encrypted for (step 7 of the walkthrough). `ssh-keygen -lf <key>` on the host says which file has the first fingerprint |
| a `GITZ_SSH_KEY` with a path of the host in the first line gitz prints (`.git/.env found and imported: GITZ_SSH_KEY`) | the env file of the repository wins over `-e` and over the image, and its path doesn't exist in the container. A fingerprint (`SHA256:...`) in that file works on both sides |
| `git@github.com: Permission denied (publickey)` | none of the mounted keys is known to that account: `dgit ssh-add -l` shows what was offered |
| `fatal: not a git repository` | the mounted directory is not the root of a repository |
| `Author identity unknown` | no name and email: [2](#2-dgit-for-every-day) |
| `gitz: ... version GLIBC_2.39 not found` | the base image was changed to an older one |
