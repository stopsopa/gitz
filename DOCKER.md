# gitz in a docker container: decoding the listed files

How to set up an image so that the files listed in `gitz.sh` are decoded **inside the
container**, with a private ssh key which is mounted into it. Everything gitz needs is then in
the container: `git`, `gitz`, an ssh-agent of its own and the key loaded into it. Nothing of
the host is used besides the key file.

(The other way, the ssh-agent of the host given to the container as a socket, is in
[README.md, Docker](README.md#using-it-in-a-container). For GitHub Actions:
[GITHUB_ACTIONS.md](GITHUB_ACTIONS.md).)

Every block of this page was run with `gitz v0.3.1` on `debian:13.2-slim`
(`OpenSSH 10.0`, docker 29).

1. [What has to be there](#1-what-has-to-be-there)
2. [docker/Dockerfile](#2-dockerdockerfile)
3. [docker/entrypoint.sh](#3-dockerentrypointsh)
4. [Run it](#4-run-it)
5. [Check that it works](#5-check-that-it-works)
6. [A key with a passphrase](#6-a-key-with-a-passphrase)
7. [Decoding during docker build](#7-decoding-during-docker-build)
8. [What can go wrong](#8-what-can-go-wrong)

## 1. What has to be there

gitz never reads a private key to decrypt: it asks an **ssh-agent** for a signature. So a key
file alone is not enough, an agent has to run in the container and the key has to be loaded
into it. Four things, in this order:

| | What | Where it comes from |
|---|---|---|
| 1 | `gitz`, `git`, `ssh-agent`, `ssh-add` in the image | Dockerfile |
| 2 | the private key, as a file | mounted at `docker run` (**never** copied into the image) |
| 3 | an ssh-agent running, the key loaded in it | the entrypoint, at every start of the container |
| 4 | `gitz init` in the repository | the entrypoint: it ties the clone to gitz and decrypts the listed files |

And two variables which tell gitz where 2 and 3 are: `SSH_AUTH_SOCK` (the socket of the
agent) and `GITZ_SSH_KEY` (which key of the agent). Both get a fixed value in the Dockerfile,
so they are the same in the entrypoint, in the main process and in every `docker exec`.

**The key has to be the one the files are encrypted for** (`gitz status` on your machine shows
its fingerprint for every listed file). The files of a repository are encrypted for one key, so
this is the key you use yourself, or the repository is `gitz rekey`ed to a key made for this.

## 2. docker/Dockerfile

```dockerfile
# syntax=docker/dockerfile:1

# one stage for each architecture, docker picks one by TARGETARCH (amd64 | arm64)
FROM scratch AS gitz-amd64
ADD --checksum=sha256:ae44bb6eb74911a3beed3eb6f2894b050c869753e35497196b4cc2fa84415d2f --chmod=755 \
    https://github.com/stopsopaorg/gitz/releases/download/v0.3.1/gitz-linux-x64 \
    /gitz

FROM scratch AS gitz-arm64
ADD --checksum=sha256:c79c517eac7405956c52cd0c3b9f833f8a763182af4ffd3a6ae2745a1d5b89e7 --chmod=755 \
    https://github.com/stopsopaorg/gitz/releases/download/v0.3.1/gitz-linux-arm64 \
    /gitz

FROM gitz-${TARGETARCH} AS gitz

FROM debian:13.2-slim

# git:            gitz starts git for everything it does
# openssh-client: ssh-agent and ssh-add
RUN apt-get update \
 && apt-get install -y --no-install-recommends git openssh-client ca-certificates \
 && rm -rf /var/lib/apt/lists/*

COPY --from=gitz /gitz /usr/local/bin/gitz
COPY docker/entrypoint.sh /entrypoint.sh

# GITZ_KEY_FILE: where the private key is mounted (read by entrypoint.sh, not by gitz)
# GITZ_SSH_KEY:  the same file: gitz reads only the public part from it, to know which key
#                of the agent to ask
# SSH_AUTH_SOCK: a fixed path, so that "docker exec" finds the agent too
ENV GITZ_KEY_FILE="/run/secrets/gitz_key" \
    GITZ_SSH_KEY="/run/secrets/gitz_key" \
    SSH_AUTH_SOCK="/tmp/gitz-agent.sock"

WORKDIR /app

ENTRYPOINT ["/bin/bash", "/entrypoint.sh"]
CMD ["/bin/bash"]
```

- **The image has to have glibc 2.39 or newer**: debian 13, ubuntu 24.04. In debian 12 the
  binary of `v0.3.1` doesn't start (`version GLIBC_2.39 not found`). Not alpine (musl).
- The version of gitz is in the url and the hash belongs to that one file: change both
  together. Both are on the page of the [release](https://github.com/stopsopaorg/gitz/releases).
- `/usr/local/bin` is in `PATH`: git starts gitz by its name (the filter, the hooks).
- No key, no `ssh-add` and no `gitz init` in the Dockerfile: all of it happens when the
  container starts. A key or a decrypted file in a layer stays readable for everybody who has
  the image ([7](#7-decoding-during-docker-build) when the decoded files are needed for the build).

## 3. docker/entrypoint.sh

```sh
#
# Entrypoint of an image which uses gitz (https://github.com/stopsopaorg/gitz).
#
# Starts an ssh-agent inside of the container, loads the mounted private key into it and runs
# "gitz init" in the working directory, which decrypts the files listed in gitz.sh. Then it
# starts the command of the container.
#
# Not called by hand, the Dockerfile has:
#   ENTRYPOINT ["/bin/bash", "/entrypoint.sh"]
#
# Needs from the Dockerfile (ENV): GITZ_KEY_FILE, GITZ_SSH_KEY, SSH_AUTH_SOCK
# Needs from "docker run":         the private key mounted at ${GITZ_KEY_FILE}
#
# It stops the container (exit code 1) when a listed file can't be decrypted: the application
# never starts with an encrypted .env.
#

if [[ ! -f "${GITZ_KEY_FILE}" ]]; then
  echo "${0} error: the private key is not mounted, GITZ_KEY_FILE=>${GITZ_KEY_FILE}<"
  exit 1
fi

# exit code 2 of "ssh-add -l": no agent answers on the socket. After "docker restart" the file
# of the socket is still there and its agent is gone: it is removed and a new agent started
ssh-add -l > /dev/null 2>&1
if [[ "${?}" == "2" ]]; then
  rm -f "${SSH_AUTH_SOCK}"
  ssh-agent -a "${SSH_AUTH_SOCK}" > /dev/null
fi

# from stdin: ssh-add then doesn't refuse the file because of its owner or its permissions,
# which are the ones of the host
if ! ssh-add -q - < "${GITZ_KEY_FILE}"; then
  echo "${0} error: ssh-add failed for GITZ_KEY_FILE=>${GITZ_KEY_FILE}<"
  exit 1
fi

# no gitz.sh: not a repository which uses gitz, nothing to do
if [[ -f "gitz.sh" ]]; then
  if ! gitz init; then
    echo "${0} error: gitz init failed in >$(pwd)<"
    exit 1
  fi
fi

exec "${@}"
```

- `gitz init` is safe to run at every start: the second time it says
  `everything is already in place`.
- It exits with 1 when a listed file stays encrypted (another key, no agent), so the check
  above really stops the container.
- The agent lives as long as the container. Nothing of it is written to the image.

## 4. Run it

```sh
docker build -f docker/Dockerfile -t myproject .
```

The repository has to be a **git repository** in the container (a clone with its `.git`): the
filter of gitz lives in `.git`, and `gitz init` does nothing in a plain copy of the files.
Two ways:

**The clone of the host, mounted.** The key read-only, the repository at the `WORKDIR`:

```sh
docker run --rm -it \
  -v "${HOME}/.ssh/gitz:/run/secrets/gitz_key:ro" \
  -v "$(pwd):/app" \
  myproject
```

`gitz init` then writes into `.git` of the host and decrypts the files of the host: the same
it does when it is run there. A clone where it was run already is left as it is.

**A clone made in the container.** The entrypoint is run after the clone, by hand:

```sh
docker run --rm -it \
  -v "${HOME}/.ssh/gitz:/run/secrets/gitz_key:ro" \
  --entrypoint /bin/bash \
  myproject -c 'git clone https://github.com/you/project.git /app && cd /app && exec /bin/bash /entrypoint.sh /bin/bash'
```

docker compose (`docker/docker-compose.yml`), the same two mounts:

```yaml
services:
  app:
    build:
      context: ..
      dockerfile: docker/Dockerfile
    volumes:
      - ${GITZ_KEY_FILE_HOST}:/run/secrets/gitz_key:ro
      - ..:/app
```

with `GITZ_KEY_FILE_HOST="/Users/you/.ssh/gitz"` in `.env` (the path on the host; it is
different on every machine, so it doesn't belong in the committed file).

## 5. Check that it works

In the running container (`docker exec -it <container> /bin/bash` sees the same agent and key):

```sh
ssh-add -l                    # one line: the fingerprint of the mounted key
gitz status                   # ok ... ssh-agent: the key is loaded, a signature was made
head -n 1 .env                # plain. "#ssenc1 lines ..." would be the encrypted file
git cat-file blob HEAD:.env   # what git stores: #ssenc1 ..., #slot ...
```

What a good start prints (a fresh clone):

```text
filter, diff and merge of gitz defined in .git/config
.git/info/attributes updated ("* filter=gitz" and the listed files)
hooks installed: pre-commit, pre-push, post-checkout, post-merge
decrypted: .env
gitz is ready in this repository.
```

From then on git in the container works like on the host: `git pull` decrypts, `git add`
encrypts.

## 6. A key with a passphrase

`ssh-add` has no terminal to ask on in an entrypoint. Give it a program which prints the
passphrase (`SSH_ASKPASS`), and the passphrase as a second mounted file. In
`docker/entrypoint.sh`, in place of the `ssh-add` block:

```sh
# GITZ_KEY_PASSPHRASE_FILE: a mounted file with the passphrase in its first line
cat <<'EEE' > /tmp/gitz-askpass.sh
#!/bin/bash
head -n 1 "${GITZ_KEY_PASSPHRASE_FILE}"
EEE
chmod 700 /tmp/gitz-askpass.sh

if ! SSH_ASKPASS="/tmp/gitz-askpass.sh" SSH_ASKPASS_REQUIRE="force" ssh-add -q - < "${GITZ_KEY_FILE}"; then
  echo "${0} error: ssh-add failed for GITZ_KEY_FILE=>${GITZ_KEY_FILE}< (wrong passphrase?)"
  exit 1
fi
```

```sh
docker run ... \
  -v "/path/to/passphrase.txt:/run/secrets/gitz_key_passphrase:ro" \
  -e GITZ_KEY_PASSPHRASE_FILE="/run/secrets/gitz_key_passphrase" \
  ...
```

(This is the one script which needs the first line `#!/bin/bash` and `chmod`: ssh-add
executes it directly.) A passphrase in a file next to the key protects little; a key without
a passphrase, made only for the containers and mounted read-only, is the simpler setup.

## 7. Decoding during docker build

Only when the build itself needs a decoded file (e.g. to compile a config in). The key comes
as a **build secret**: it is there for one `RUN` and is not stored in any layer. The decoded
files are, so they stay in a stage which is thrown away and only what is needed is copied out:

```dockerfile
# syntax=docker/dockerfile:1

# "tools": everything of the Dockerfile of chapter 2 up to its last stage
FROM tools AS decoded
WORKDIR /src
# the whole clone, with .git (.dockerignore must not exclude .git)
COPY . /src/
RUN --mount=type=secret,id=gitz_key,target=/run/secrets/gitz_key \
    /bin/bash /entrypoint.sh true

FROM debian:13.2-slim
# only what the final image needs. What is copied here is plain in the image: copy a decoded
# file only when the image may be seen by nobody who must not see the file
COPY --from=decoded /src/dist/ /app/
```

```sh
docker build --secret id=gitz_key,src="${HOME}/.ssh/gitz" -f docker/Dockerfile -t myproject .
```

Don't push the `decoded` stage (also not as a build cache to a registry): it has the plain
files.

## 8. What can go wrong

| Message | Reason |
|---|---|
| `gitz: ... version GLIBC_2.39 not found` | the base image is too old: debian 13 / ubuntu 24.04 or newer |
| `entrypoint.sh error: the private key is not mounted` | no `-v <key>:/run/secrets/gitz_key:ro`, or the path on the host doesn't exist (docker then creates a directory there) |
| `Enter passphrase for (stdin):` and `ssh-add failed` | the key has a passphrase: [6](#6-a-key-with-a-passphrase) |
| `Error loading key "(stdin)": error in libcrypto` | the mounted file is not a private key (the `.pub` file, an empty file) |
| `can't be opened with this key: it is encrypted for [SHA256:...], GITZ_SSH_KEY is SHA256:...` | another key than the one the files are encrypted for. The first fingerprint is the one which is needed: `ssh-keygen -lf <key>` says which file it is |
| `fatal: detected dubious ownership in repository` | a mounted repository which belongs to another user than the one of the container (Linux hosts): `git config --global --add safe.directory /app` in the Dockerfile, or `docker run --user "$(id -u):$(id -g)"` |
| `Permission denied` on the key | a container which doesn't run as root has to be able to read the mounted file: the key belongs to the user of the host, mode `600` |
| `can't get the template of gitz.sh ...: neither curl nor wget found` | `gitz init` in a repository **without** `gitz.sh` creates it from a downloaded template. Not needed for decoding: the entrypoint runs `gitz init` only where `gitz.sh` is |
| the files are still `#ssenc1 ...` | the directory is not a git repository (copied without `.git`), or the entrypoint was replaced (`--entrypoint`) and never ran |

Rules which stay true whatever the setup:

- the private key is mounted (`-v ...:ro`, a secret of the orchestrator), never `COPY`ed, never
  an `ARG` or `ENV`
- a container which has the key can decrypt everything of that repository: give the key only
  to containers which need the plain files. A check that nothing is stored plain needs no key
  at all: `gitz verify`
