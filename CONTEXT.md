# gitz: context for an AI agent

Entry point for an agent which continues work on this project: what gitz is, where each thing
lives, how it is built, tested and released, and which document to open for which task. It
links to the other documents instead of repeating them. Rules of work (style, allowed commands,
commit notes) are in [AGENTS.md](AGENTS.md) and are not repeated here.

## 1. What gitz is

A single Rust binary (`gitz`, version in [Cargo.toml](Cargo.toml)) which keeps selected files of
a git repository **plain in the working directory and encrypted in git** (`.git` and the
remote). The key is an ssh key (`ssh-ed25519` / `ssh-rsa`) loaded in the **ssh-agent**; the
private key never leaves the agent, gitz only asks it for a signature.

- The mechanism is the **filters of git** (clean / smudge, `required`), plus `textconv` for
  diffs and a merge driver. Hooks are only guards. `gitz init` writes `* filter=gitz`, so every
  file of the repository passes through gitz, which reads the list each time.
- The list is **`gitz.sh`** in the root of the repository, committed, read and never executed:
  - `GITZ_LIST=( ... )`: files encrypted as a whole, format `ssenc1` of
    [stopsopa/encrypt](https://github.com/stopsopa/encrypt), text line by line (one edited line =
    one changed stored line), binary as a blob
  - `GITZ_ENV=( ... )` + optional `GITZ_MASK`: env files where only the **values** matched by a
    mask are encrypted (format of [securenv](https://github.com/stopsopa/securenv), `securenv:<base64>`)
- The one rule everything serves: **a listed file never gets into git plain.** Three levels:
  filter (can't be skipped), hooks `pre-commit` / `pre-push` (read what is really stored), CI
  (`gitz verify`, needs no key).
- After `gitz init` (once in every clone) everything is plain git: `git add`, `commit`, `push`, `pull`.

Commands of a person: `init`, `add`, `remove`, `status`, `verify`, `rekey`, `--env [export]`,
`--help`, `--version`, `--update`. Called by git: `filter-process`, `clean`, `smudge`,
`textconv`, `merge`, `hook <name>`.

## 2. Documents

| Document | Read it for |
|---|---|
| [README.md](README.md) | **the specification of the behaviour**: install, the key, `gitz.sh`, every command, env vars, the env file `.git/.env` / `.env`, what gitz writes into `.git`, "what stops what" (the table of guards), `GITZ_ENV`, update, docker, `GITZ_EVENT_ADD` |
| [PLAN.md](PLAN.md) | the original design: why filters and not hooks, the table of guards, decisions (`* filter=gitz`, everything per repository, nothing global). Its release part (`tag.sh`) is replaced by [RELEASE.md](RELEASE.md) |
| [RELEASE.md](RELEASE.md) | release-please flow: Conventional Commits decide the version, merging the pull request "chore(main): release x.y.z" is the release; the three workflows; where the version lives (`GITZ_VERSION` at compile time) |
| [CHANGELOG.md](CHANGELOG.md) | history. Sections from `0.4.0` are generated (never edit by hand); `v0.0.1` - `v0.0.4` handwritten and describe why features are the way they are |
| [ENV_VARS.md](ENV_VARS.md) | the instruction the env file (`.git/.env`, else `.env`, wins over the shell, a tracked `.env` is not read) and `--env` were built from; also the required layout of `--help` with an env file |
| [REFORMAT.md](REFORMAT.md) | the instruction for the layout of env vars in `--help`: a record list, values between `>` and `<`, no line over 100 characters |
| [DOCKER.md](DOCKER.md) | decoding in a container: Dockerfile + entrypoint with an ssh-agent inside, a mounted key, build secrets |
| [GITHUB_ACTIONS.md](GITHUB_ACTIONS.md) | decoding in a workflow: the key as a secret, loaded into an agent on the runner |
| [example/SUMMARY.md](example/SUMMARY.md) | the main paths by hand in `example/tmp/`; the same as a script: [example/auto.sh](example/auto.sh) (31 checked steps) |
| [example/rekey/REKEY.md](example/rekey/REKEY.md) | a rekey by hand, two temporary keys |
| [example/git_in_docker/GIT_IN_DOCKER.md](example/git_in_docker/GIT_IN_DOCKER.md), [DOCKER_GIT_CONTINUATION.md](example/git_in_docker/DOCKER_GIT_CONTINUATION.md) | one image with git + gitz + its own agent, for a machine without them |
| [example/gitz-verify.yml](example/gitz-verify.yml) | the GitHub action which runs `gitz verify` (no key) |
| `tests/NNN/EXPLANATION.md` | what each test proves, see [4](#4-tests) |
| [runner.md](runner.md) | notes about the self-hosted GitHub runner (mostly screenshots as data, little text) |
| [SETUP_PROMPT.md](SETUP_PROMPT.md) | the first prompt of the project (about gpg), history only |

Known stale spots, don't trust them: README "Development" says tests `001 ... 010` (there are
17); README links `example/git_in_docker/DOCKER_GIT.md` (the file is `DOCKER_GIT_CONTINUATION.md`);
docker / GitHub Actions examples pin `v0.3.1`.

## 3. Source

The map is in the top comment of [src/main.rs](src/main.rs):

| File | Role |
|---|---|
| [src/main.rs](src/main.rs) | arguments, `--help`, `--version`, dispatch |
| [src/config.rs](src/config.rs) | parser of `gitz.sh`: `GITZ_LIST`, `GITZ_ENV`, `GITZ_MASK` |
| [src/crypto.rs](src/crypto.rs) | the key (`GITZ_SSH_KEY`: private key path, `.pub` path or `SHA256:` fingerprint) and the `ssenc` library |
| [src/repo.rs](src/repo.rs) | what gitz asks git for and writes into `.git` (config, attributes, hooks) |
| [src/filter.rs](src/filter.rs) | called by git: clean, smudge, textconv, merge |
| [src/guard.rs](src/guard.rs) | hooks and `gitz verify` |
| [src/commands.rs](src/commands.rs) | `init`, `add`, `remove`, `status`, `rekey` |
| [src/envcmd.rs](src/envcmd.rs), [src/envcrypt.rs](src/envcrypt.rs), [src/agent.rs](src/agent.rs) | `GITZ_ENV`: in init / status / rekey, the securenv format, the signature of the agent for the password |
| [src/envfile.rs](src/envfile.rs) | `.git/.env` or `.env` of a repository, loaded first thing in `main` |
| [src/events.rs](src/events.rs) | `GITZ_EVENT_ADD` |
| [src/login.rs](src/login.rs) | `gitz status`: will the key be in the agent after a restart |
| [src/update.rs](src/update.rs) | `gitz --update` |
| [src/util.rs](src/util.rs) | shared helpers |

Around it:

- [compile.sh](compile.sh): clones the encryption library to `__linked/encrypt` (a path
  dependency of [Cargo.toml](Cargo.toml), not from crates.io), `cargo build --release`, copies
  the result to `bin/<arch>/gitz`. Without `GITZ_VERSION` the binary reports `dev` ([build.rs](build.rs))
- [gitz.template.sh](gitz.template.sh): what `gitz init` writes as a new `gitz.sh` (served from
  GitHub, `GITZ_TEMPLATE` overrides). [gitz.sh](gitz.sh): the list of this repository itself
- [shell/GITZ_EVENT_ADD.sh](shell/GITZ_EVENT_ADD.sh): the example command of the event
- [bash/test.sh](bash/test.sh): the test library; [bash/release_notes.sh](bash/release_notes.sh):
  install part of the release page; [bash/detect_arch.sh](bash/detect_arch.sh)
- [xx.ts](xx.ts): shortcuts (`compile`, `test`, `example`, `release notes preview`), skill `xx`
- `__linked/`: symlinks to other projects ([__linked.json](__linked.json)). **Never traverse
  it**, open only an explicitly named path

## 4. Tests

```sh
/bin/bash compile.sh          # first: the tests need bin/<arch>/gitz
/bin/bash tests/test.sh       # cargo test, then tests/001 ... 017, stops at the first failure
/bin/bash tests/003/test.sh   # one test alone
```

How they are built ([tests/test.sh](tests/test.sh), [tests/_lib.sh](tests/_lib.sh), skill `bash-tests`):

- one directory for each test: `tests/NNN/test.sh`, `EXPLANATION.md` (what it proves),
  `.gitignore` for `tmp/`. A new test is also added to the list and the calls in [tests/test.sh](tests/test.sh)
- every check is `COMMAND` + `EXPECTED_STDOUT` + `EXPECTED_STDERR` + `EXPECTED_CODE`, then
  `test "name"` (function of [bash/test.sh](bash/test.sh)); `COMMAND` runs by `eval` in a subshell
- **real repositories** in `tests/NNN/tmp/` (a working one, a bare remote, more clones), left
  there after the run to look at
- **isolated**: own `HOME`, own git config, two generated keys (`KEY1`, `KEY2`, `FP1`, `FP2`),
  a **private ssh-agent** (`${WORK}/agent.sock`), `GITZ_TEMPLATE` local (no network),
  `GITZ_CHECK_RESTART=false`. Nothing of the developer is read or changed
- unit tests live in the `src/*.rs` files (`cargo test`)

| Test | Covers |
|---|---|
| [001](tests/001/EXPLANATION.md) | `--help`, `--version`, which commands need `GITZ_SSH_KEY`, three ways to name the key |
| [002](tests/002/EXPLANATION.md) | init, add, commit, push: plain here, encrypted in git and on the remote; one edited line = one stored line; status |
| [003](tests/003/EXPLANATION.md) | a second clone: encrypted until `gitz init`, pull and push both ways |
| [004](tests/004/EXPLANATION.md) | guards of the filter: no key, broken `gitz.sh`, a line deleted, a rename; `gitz remove` |
| [005](tests/005/EXPLANATION.md) | guards which read what is stored: `pre-commit`, `pre-push`, `verify`, a clone without init |
| [006](tests/006/EXPLANATION.md) | rekey, `--rewrap-only` |
| [007](tests/007/EXPLANATION.md) | `git diff`, `git log -p`, merges and conflicts |
| [008](tests/008/EXPLANATION.md) | init in detail: existing hooks, `core.hooksPath`, another filter, the template, odd file names |
| [009](tests/009/EXPLANATION.md) | `--update` against a local releases directory (compiles gitz three times, slow) |
| [010](tests/010/EXPLANATION.md) | `example/auto.sh` with the private agent of the test |
| [011](tests/011/EXPLANATION.md) | `GITZ_EVENT_ADD`: the frame, paths on stdin, exit code |
| [012](tests/012/EXPLANATION.md) | `shell/GITZ_EVENT_ADD.sh` |
| [013](tests/013/EXPLANATION.md) | `.git/.env` wins over the shell; `gitz --env` |
| [014](tests/014/EXPLANATION.md) | `.env` (no `.git/.env`; not when git tracks it) |
| [015](tests/015/EXPLANATION.md) | symbolic links in `gitz add` |
| [016](tests/016/EXPLANATION.md) | `GITZ_ENV` through the filter: the mask, `GITZ_MASK`, the key, the guards |
| [017](tests/017/EXPLANATION.md) | `GITZ_ENV` in a team: clone, pull, merge, status, rekey, verify |

A change of behaviour is finished when: the test of that area (or a new `tests/NNN`) covers it,
its `EXPLANATION.md` and the list in `tests/test.sh` say so, README describes it, and the
whole suite passes.

## 5. CI and release

- [.github/workflows/build.yml](.github/workflows/build.yml): job `test` (`compile.sh`,
  `tests/test.sh`), then the binaries `gitz-darwin-arm64`, `gitz-linux-x64`, `gitz-linux-arm64`.
  Called by the other two
- [.github/workflows/ci.yml](.github/workflows/ci.yml): every branch but `main`. No
  `pull_request` trigger, on purpose ([RELEASE.md](RELEASE.md))
- [.github/workflows/release.yml](.github/workflows/release.yml): every push to `main`:
  release-please, build, and after a release `publish` (binaries + `SHA256SUMS.txt`)
- the version is never typed: commit type = bump (`feat` minor, `fix` / `perf` patch, `!` +
  `BREAKING CHANGE:` major). The subject of a `feat` / `fix` is read by users on the release
  page: a sentence about gitz, not about the code
- linux binaries need glibc 2.39+ (debian 13, ubuntu 24.04), not musl

## 6. Things easy to get wrong

- `gitz add` / `gitz remove` change **only `gitz.sh`**, they stage nothing; `gitz rekey` does stage
- `gitz.sh` is parsed, never executed: no variables, no commands, only files, never a directory
- nothing global: everything `gitz init` writes is inside `.git` of that clone
- `--env` and the filter keep stdout pure; `--version` is exactly one line (`--update` compares it)
- a file is on `GITZ_LIST` or on `GITZ_ENV`, never both; pairs `"a::b"` in `GITZ_ENV` and
  `gitz encrypt` / `gitz decrypt` were removed in `1.0.0`
- git starts gitz by name: it has to be the first `gitz` in `PATH` (the tests put `bin/<arch>` first)
