# gitz in GitHub Actions: decoding the listed files

How a workflow gets the files listed in `gitz.sh` decoded: the private key is a secret of the
repository, a step loads it into an ssh-agent on the runner, `gitz init` decrypts.

A workflow which only **checks** that nothing is stored plain needs no key and none of this:
[example/gitz-verify.yml](example/gitz-verify.yml). In a docker container:
[DOCKER.md](DOCKER.md).

The shell lines of the steps were run with `gitz v0.3.1` in an `ubuntu:24.04` container
(what `ubuntu-latest` is); the workflow as a whole was not run on GitHub.

1. [What has to be there](#1-what-has-to-be-there)
2. [The secret](#2-the-secret)
3. [The workflow](#3-the-workflow)
4. [What each step is for](#4-what-each-step-is-for)
5. [What can go wrong](#5-what-can-go-wrong)

## 1. What has to be there

After `actions/checkout` the runner has a clone like every fresh clone: the list (`gitz.sh`)
is there, the filter is not, the listed files are in the working directory as they are
stored, encrypted. gitz never reads a private key to decrypt, it asks an **ssh-agent** for a
signature. So:

| | What | Step |
|---|---|---|
| 1 | the clone | `actions/checkout` |
| 2 | `gitz` in `PATH` (`git`, `ssh-agent`, `ssh-add` are on the runner already) | Install gitz |
| 3 | an ssh-agent running, the key of the secret loaded in it, `SSH_AUTH_SOCK` and `GITZ_SSH_KEY` defined for the next steps | Load the key |
| 4 | `gitz init`: ties the clone to gitz and decrypts the listed files | Decode |

## 2. The secret

**The key has to be the one the files are encrypted for** (`gitz status` on your machine shows
its fingerprint for every listed file). The files of a repository are encrypted for one key.

The whole private key file goes into a secret of the repository, named `GITZ_SSH_PRIVATE_KEY`:

```sh
gh secret set GITZ_SSH_PRIVATE_KEY < ~/.ssh/gitz
```

or by hand: Settings, Secrets and variables, Actions, New repository secret, and paste the
content of the file with its first and last line (`-----BEGIN OPENSSH PRIVATE KEY-----` ...
`-----END OPENSSH PRIVATE KEY-----`).

- **A key without a passphrase.** Nobody can type one on a runner. When your own key has one,
  make a key for CI and `gitz rekey` the repository to it, or keep the passphrase as a second
  secret ([5](#5-what-can-go-wrong)).
- Everybody who can change a workflow of the repository can use the secret, so can read
  every listed file. A secret of an *environment* with required reviewers narrows that down.
- **A pull request from a fork gets no secrets**: the workflow below skips the decoding there
  instead of failing.

## 3. The workflow

`.github/workflows/decode.yml`:

```yaml
name: decode

on:
  push:
  pull_request:

permissions:
  contents: read

jobs:
  decode:
    runs-on: ubuntu-latest
    timeout-minutes: 5
    # no secrets in a pull request from a fork: nothing to decode with
    if: github.event_name != 'pull_request' || github.event.pull_request.head.repo.full_name == github.repository
    steps:
      - name: Checkout repository
        uses: actions/checkout@v7

      # the version is in the url, the hash belongs to that one file: change both together
      # (the page of the release has both)
      - name: Install gitz
        run: |
          curl -fL -o gitz https://github.com/stopsopaorg/gitz/releases/download/v0.3.1/gitz-linux-x64
          echo "ae44bb6eb74911a3beed3eb6f2894b050c869753e35497196b4cc2fa84415d2f  gitz" | sha256sum -c -
          sudo install -m 755 gitz /usr/local/bin/gitz
          rm gitz
          gitz --version

      # an ssh-agent of this job, the key from the secret loaded into it.
      # GITHUB_ENV: the next steps get the three variables
      - name: Load the key into an ssh-agent
        env:
          GITZ_SSH_PRIVATE_KEY: ${{ secrets.GITZ_SSH_PRIVATE_KEY }}
        run: |
          if [[ -z "${GITZ_SSH_PRIVATE_KEY}" ]]; then
            echo "${0} error: the secret GITZ_SSH_PRIVATE_KEY is not defined"
            exit 1
          fi
          eval "$(ssh-agent -s -a "${RUNNER_TEMP}/gitz-agent.sock")" > /dev/null
          ssh-add -q - <<< "${GITZ_SSH_PRIVATE_KEY}"
          cat <<EEE >> "${GITHUB_ENV}"
          SSH_AUTH_SOCK=${SSH_AUTH_SOCK}
          SSH_AGENT_PID=${SSH_AGENT_PID}
          GITZ_SSH_KEY=$(ssh-add -l -E sha256 | cut -d " " -f 2)
          EEE

      # exit code 1 when a listed file stays encrypted: the job stops here
      - name: Decode the listed files
        run: gitz init

      # from here the listed files are plain
      - name: Use them
        run: |
          gitz status
          # ... your build, your tests

      - name: Stop the ssh-agent
        if: always()
        run: |
          if [[ -n "${SSH_AGENT_PID}" ]]; then
            ssh-agent -k
          fi
```

## 4. What each step is for

- **Checkout**: nothing special. The default (the last commit only) is enough to decode;
  `fetch-depth: 0` is needed only for `gitz verify` of a range of commits.
- **Install gitz**: a pinned release and its checksum, not `releases/latest`: a job which has
  the key should not run a binary it didn't check. `ubuntu-latest` (24.04) has the glibc the
  binary needs (2.39); `ubuntu-22.04` doesn't. A runner on arm64: `gitz-linux-arm64`,
  `c79c517eac7405956c52cd0c3b9f833f8a763182af4ffd3a6ae2745a1d5b89e7`.
- **Load the key**:
  - the secret comes in as an environment variable of this one step (`env:`), never written
    into the script with `${{ }}` and never to a file: `ssh-add -` reads it from stdin
  - `GITZ_SSH_KEY` is the fingerprint, read from the agent, which has only this key. No key
    file exists on the runner, and gitz needs none
  - the socket is in `RUNNER_TEMP`, a directory of this job
- **Decode**: `gitz init` prints `decrypted: .env, ...` and `gitz is ready in this repository.`
  From then on git on the runner works like on your machine: a later `git checkout` or
  `git pull` in the job decrypts too.
- **Stop the ssh-agent**: `if: always()`, also after a failed step. A hosted runner is thrown
  away after the job anyway; on a self-hosted one the agent would stay with the key in it.

Things not to do in the steps after it:

- don't print a decoded file (`cat .env`): GitHub masks only the secret itself in the log, not
  what was decrypted with it
- don't upload decoded files as an artifact or put them in a cache, and don't `docker push`
  an image they were copied into: all of these outlive the job
- a job which only needs to know that nothing is stored plain should not get the key:
  `gitz verify`, [example/gitz-verify.yml](example/gitz-verify.yml)

## 5. What can go wrong

| Message | Reason |
|---|---|
| `error: the secret GITZ_SSH_PRIVATE_KEY is not defined` | the secret has another name, belongs to an environment the job doesn't name, or the run is of a fork / of dependabot (they get no secrets) |
| `Error loading key "(stdin)": error in libcrypto` | the secret is not the whole private key: the public key was pasted, or the first / last line is missing |
| `Enter passphrase for (stdin):` and the step fails | the key has a passphrase. A second secret and a program which prints it: `SSH_ASKPASS=<script> SSH_ASKPASS_REQUIRE=force ssh-add -q - <<< "${GITZ_SSH_PRIVATE_KEY}"`, the script and why in [DOCKER.md, 6](DOCKER.md#6-a-key-with-a-passphrase) |
| `can't be opened with this key: it is encrypted for [SHA256:...], GITZ_SSH_KEY is SHA256:...` | another key than the one the files are encrypted for. The first fingerprint is the one which is needed: `ssh-keygen -lf <key>` says which file it is. After a `gitz rekey` the secret has to be changed too |
| `gitz: ... version GLIBC_2.39 not found` | the runner is older than ubuntu 24.04 |
| `sha256sum: WARNING: 1 computed checksum did NOT match` | the version in the url was changed without the hash |
| a later step sees the files encrypted | it runs in another job: every job has its own runner and its own clone, the four steps belong in each job which needs the plain files |

A job which runs in a container (`container:` of the job, or `docker run` in a step): the
agent of the runner is not in it. Either do the same steps inside of it, or
[DOCKER.md](DOCKER.md).
