# Release

How a version of gitz gets out: commits written as [Conventional Commits](https://www.conventionalcommits.org)
decide the version number and write the changelog, one merge of a pull request is the decision "release now", and
GitHub Actions builds the binaries and attaches them to the release. Nobody types a version number, a tag or a
changelog by hand.

```
commits on main ──> release-please keeps PR "chore(main): release x.y.z" up to date
                                         │
                                  you merge the PR
                                         │
                     tag vx.y.z + GitHub release with the notes
                                         │
     job "publish": gitz-darwin-arm64, gitz-linux-x64, gitz-linux-arm64, SHA256SUMS.txt
     attached to the release, the commands to install and verify added below the notes
```

The same flow as in [stopsopa/agentsmd-studio](https://github.com/stopsopa/agentsmd-studio/blob/main/RELEASE.md),
with what a command line program needs instead of a mac app.

## Tools

| tool | where | role |
| --- | --- | --- |
| Conventional Commits | every commit message | the only input: type of the commit = size of the version bump, subject = line of the changelog |
| [release-please](https://github.com/googleapis/release-please) (`googleapis/release-please-action@v5`) | `.github/workflows/release.yml`, job `release-please` | reads the commits, keeps the release pull request, after its merge creates the tag and the GitHub release |
| `release-please-config.json` | root | what is released (release type `rust`) |
| `.release-please-manifest.json` | root | the last released version (`{ ".": "0.3.2" }`), release-please counts from it |
| `.github/workflows/build.yml` | called by the two workflows below, never started on its own | job `test` (`compile.sh`, `tests/test.sh`), then job `build-matrix`: the binary of each of the three platforms |
| `.github/workflows/release.yml` | every push to `main` | `release-please`, `build`, and after a release `publish` |
| `gh release upload`, `gh release edit` | job `publish` | attach the files, add the install commands (`bash/release_notes.sh`) below the notes |
| `.github/workflows/ci.yml` | branches other than `main` | `build.yml`: tests + binaries, releases nothing. No `pull_request` trigger, see "The release pull request must not start a workflow" |

No `tag.sh`, no `xx publish`, no manual `git tag`, no section of the changelog written before the release.

## Commit message = version bump

release-please looks only at the first line (and at a `BREAKING CHANGE:` footer):

| commit | bump | in the changelog |
| --- | --- | --- |
| `feat(scope): ...` | minor `0.3.2 -> 0.4.0` | section "Features" |
| `fix(scope): ...`, `perf(scope): ...` | patch `0.3.2 -> 0.3.3` | "Bug Fixes" / "Performance Improvements" |
| any type with `!` (`feat!: ...`) + footer `BREAKING CHANGE: ...` | major | "⚠ BREAKING CHANGES" |
| `docs`, `refactor`, `test`, `chore`, `ci`, `build`, `style` | none | not listed |

- The biggest bump among the commits since the last release wins: ten `fix` + one `feat` = one minor release.
- Only commits without a bump since the last release: no release pull request is opened at all. The same for
  commits which are not Conventional Commits (`tweaks`, `updates`): release-please doesn't see them.
- While the version is below `1.0.0` release-please keeps these rules the same here (a `feat` is a minor bump).
- The subject of a `feat` / `fix` commit is read by the users of gitz, on the release page: a sentence about
  gitz (`fix(status): say which key a file is encrypted for`), not about the code. Imperative, lowercase,
  the final state and not the process.

## What happens, step by step

1. **Push to `main`.** Workflow `release` starts. Job `release-please` runs, then job `build` (tests and the
   three binaries, as after every push: `main` is always checked).
2. **Release pull request.** release-please takes all commits on `main` after the last release tag, and opens (or
   updates - there is always at most one) the pull request **"chore(main): release x.y.z"** from the branch
   `release-please--branches--main--components--gitz`. The pull request contains exactly one commit which
   changes:

   | file | change |
   | --- | --- |
   | `Cargo.toml` | `package.version` |
   | `Cargo.lock` | the version of package `gitz` |
   | `.release-please-manifest.json` | the new version |
   | `CHANGELOG.md` | new section at the top |

   Every next push to `main` rewrites that pull request: the version may grow (a `feat` arrived after only `fix`
   commits), the changelog gets the new lines. Nothing is released yet, job `publish` is skipped and the
   binaries of job `build` report `dev`.
3. **Merge of the pull request = the release.** That is the only manual step and the moment of decision. Merge
   it in GitHub when you want the version out.
4. **Tag and GitHub release.** The merge is a push to `main`, so the workflow runs again. This time release-please
   sees its own merged release commit: it creates the tag `vx.y.z` on `main` and the GitHub release with the same
   notes as the new section of `CHANGELOG.md`. Output `release_created` is `true`, output `tag_name` is the tag.
5. **Build.** Job `build` gets the tag as input `version`: tests, then the three binaries compiled with
   `GITZ_VERSION=vx.y.z` (`gitz --version` prints `gitz vx.y.z`).
6. **Publish.** Job `publish` (condition: `release_created == 'true'`, and `build` passed) checks that the tag is
   the version of `Cargo.toml`, writes `SHA256SUMS.txt`, runs `gh release upload vx.y.z release-dist/* --clobber`
   and adds the output of `bash/release_notes.sh` (how to update, a block of commands for each platform:
   download + verify the checksum, the table of checksums) below the notes of the release.
7. **Done.** The release page has the three binaries and `SHA256SUMS.txt`,
   [releases/latest](https://github.com/stopsopaorg/gitz/releases/latest) points to it, `gitz --update` installs it.

A failing test in step 5 leaves a release without files: fix it on `main` and re-run the job, or release the fix
as the next patch version. Until then (and for the few minutes between step 4 and step 7 of every release)
`gitz --update` finds the new tag, fails on the download of `SHA256SUMS.txt` and changes nothing.

## How the commit messages end up in the release

The changelog is not written by anybody, it is assembled:

1. release-please lists the commits of `main` between the last release tag and `HEAD`.
2. Each first line is parsed as `type(scope): subject`. Commits with a type which doesn't bump the version
   (`docs`, `chore`, `style` ...) and commits which are not Conventional Commits are dropped.
3. The rest is grouped by type into sections, each line gets the scope in bold and a link to its commit:

   ```md
   ## [0.4.0](https://github.com/stopsopaorg/gitz/compare/v0.3.2...v0.4.0) (2026-12-27)

   ### Features

   * **env:** decrypt the values of an env file with the key of the ssh-agent ([c25fa31](...))
   ```

4. That text goes to two places: the top of `CHANGELOG.md` (through the release pull request) and the body of the
   GitHub release (after the merge). Job `publish` adds the install commands below it on the release page only.

The body of a commit (the list of changes) is not copied, only the header - and the text of a
`BREAKING CHANGE:` footer. The sections of `CHANGELOG.md` up to `v0.0.4` were written by hand, in the old flow.

## Everyday use

```sh
# is there something to release?  -> the open pull request "chore(main): release x.y.z"
gh pr list --search "chore(main): release"

# release it
gh pr merge <number> --merge

# watch the build, then see the files
gh run watch
gh release view --web
```

After the merge `main` has two new commits (the release commit of the bot and the merge commit): `git pull`
before the next work, otherwise the next push is rejected.

`xx "release notes preview" v1.2.3` prints the install part of the release page without releasing anything.

## Where the version is

| place | written by | read by |
| --- | --- | --- |
| tag `vx.y.z` | release-please, after the merge | `gitz --update` (through `releases/latest`), the urls of the files |
| `Cargo.toml`, `Cargo.lock` | release-please, in the release pull request | cargo. Not the binary |
| `GITZ_VERSION` at compile time (`build.rs`) | job `build`, from output `tag_name` | `gitz --version`, `gitz --update` (compares it with the tag) |

A binary built without `GITZ_VERSION` (every local `compile.sh`, every run which is not a release) reports `dev`
and refuses to `--update`, whatever `Cargo.toml` says. Job `publish` fails before it uploads anything when the tag
and `Cargo.toml` differ.

## One-time setup of a repository

- **Settings > Actions > General > Workflow permissions**: tick **Allow GitHub Actions to create and approve pull
  requests**. Without it the first run fails with "GitHub Actions is not permitted to create or approve pull
  requests" - the failed run prints this instruction in its summary. From a terminal:

  ```sh
  gh api -X PUT repos/stopsopaorg/gitz/actions/permissions/workflow \
    -f default_workflow_permissions=read -F can_approve_pull_request_reviews=true
  ```

- The workflow itself asks for `contents: write` and `pull-requests: write` (job `release-please`) and
  `contents: write` (job `publish`), the default `GITHUB_TOKEN` is enough: no secrets, no personal access token.
  Exception: the project keeps the trigger `pull_request` - then a secret `RELEASE_PLEASE_TOKEN` has to be
  created by hand, see variant B in the next section.
- `.release-please-manifest.json` and `Cargo.toml` start with the version of the last tag made by hand
  (`0.3.2`, tag `v0.3.2`): release-please reads the commits after that tag.

## The release pull request must not start a workflow

> **AI, when this document is used to set up release in another project:** bring this section up before
> changing anything. Look at the workflows of that project for the trigger `pull_request` and ask which
> variant is wanted:
>
> - **A** (this repository): remove the trigger `pull_request`, nothing to do by hand
> - **B**: keep `pull_request` and run release-please with an own token - then say clearly that a personal
>   access token and the secret `RELEASE_PLEASE_TOKEN` have to be created **by hand**, and that pushing the
>   workflow alone is not enough
>
> Don't finish the setup without that answer: otherwise "Approve and run" has to be pressed after every push
> to `main`.

The pull request "chore(main): release x.y.z" is opened by GitHub Actions (`github-actions[bot]`), and GitHub holds
every run started by such a pull request ("This workflow is awaiting approval from a maintainer") until somebody
presses "Approve and run" - again after every push to `main`, because release-please updates the pull request
every time.

How to confirm that a run is held for this reason:

```sh
gh api repos/<owner>/<repo>/actions/runs/<run id> --jq '{event,conclusion,actor:.actor.login}'
# {"actor":"github-actions[bot]","conclusion":"action_required","event":"pull_request"}
```

No setting of the repository switches it off. Settings > Actions > General > "Approval for running fork pull
request workflows from contributors" (`first_time_contributors` and the others) is about forks only and
changes nothing here.

So no workflow of this repository has the trigger `pull_request`:

```yaml
# .github/workflows/ci.yml
on:
  push:
    branches-ignore:
      - main
      - "release-please--**"
```

- Every branch is checked when it is pushed, which covers the branches of pull requests too.
- Nothing is lost for the release pull request: it changes only version files and the changelog, the code in it
  was checked when it was pushed to `main`, and job `build` tests it again after the merge.
- Not covered: pull requests from forks. When this repository starts to take those: a token of a GitHub App or
  a personal access token as input `token` of `googleapis/release-please-action`, and `pull_request` back in
  `ci.yml`. `paths-ignore` of the files of the release pull request is wrong here: a real pull request which
  changes only `Cargo.toml` (a dependency) would skip its checks.
- A condition on a job (`if: github.actor != 'github-actions[bot]'`) doesn't work: the whole run waits for
  approval before any job is looked at.

### Variant B: keep `pull_request`, release-please with an own token

For a project which needs `pull_request` (pull requests from forks, required status checks of the pull
request). Used in `stopsopaorg/agentsmd-studio`. The release pull request is then made by the owner of the
token, not by `github-actions[bot]`, so nothing is held.

By hand, pushing the workflow alone is not enough (without the secret it falls back to `GITHUB_TOKEN` and
the button stays):

1. Settings of the account > Developer settings > Fine-grained tokens > new token. Resource owner: the
   organisation, repository access: only that repository, permissions **Contents** and **Pull requests**
   "Read and write". The organisation may have to approve the token.

   Suggested values of the form (AI: fill in the real owner and repository and give them ready to paste):
   - **Token name**: `release-please-<repo>`, for example `release-please-agentsmd-studio` (one token for
     many repositories of the organisation: `release-please-<owner>`)
   - **Description**: `release-please in <owner>/<repo>: opens and updates the release pull request so ci
     runs without "Approve and run". Stored as secret RELEASE_PLEASE_TOKEN. Contents + Pull requests: read
     and write.`
   - **Expiration**: any, but after it the secret has to be renewed

2. `gh secret set RELEASE_PLEASE_TOKEN --repo <owner>/<repo>`

In the workflow:

```yaml
- uses: googleapis/release-please-action@v5
  with:
    token: ${{ secrets.RELEASE_PLEASE_TOKEN || github.token }}
```

- A release pull request which is already open stays held until release-please updates it: approve it one
  last time or close it.
- The pull request and the release are authored by the owner of the token.
- The token expires: after that the action ends with an authorisation error, renew the secret then.
- Pushes made with it trigger other workflows too (those made with `GITHUB_TOKEN` don't): check that nothing
  loops.
- A token of a GitHub App (`actions/create-github-app-token`) does the same without being tied to a person
  and without an expiry to watch - better for many repositories.

Check, once the release pull request exists (after the first `feat` / `fix` pushed to `main`):

```sh
# must print nothing
gh api "repos/stopsopaorg/gitz/actions/runs?status=action_required" -q '.workflow_runs[] | [.name, .event, .head_branch] | @tsv'
```

## Good to know

- Force a version: a commit with the footer `Release-As: 1.0.0` makes the next release exactly that.
- Wrong line in the changelog before the release: edit `CHANGELOG.md` in the release pull request - but the next
  push to `main` regenerates it. A lasting fix is a correct commit message.
- Tags live on `main`. The release branch exists only as long as its pull request is open.
- Re-running job `publish` is safe: files are replaced (`--clobber`), the install part of the notes is replaced
  (everything from the line `<!-- gitz:install -->`), not added again.
- Pushing a tag by hand starts nothing any more.
