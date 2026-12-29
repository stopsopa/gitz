# Instruction: a repository moved to another GitHub owner, fix everything which names the old place

This is an instruction for an AI agent working in a repository which was **transferred on
GitHub from one owner to another** (a user to an organization, an organization to a user, or
renamed). The transfer itself is done already. What is left is everything which still names
the old location: files of the repository, and the notes of the releases which are online.

It was written after doing exactly this for `gitz` (`stopsopa/gitz` -> `stopsopaorg/gitz`):
87 places in 20 files, and the notes of 10 releases. It works in both directions and for any
repository: nothing below depends on the names.

## 0. The two names

Everything is driven by two values. Find them, **say them back to the user and wait for a
"yes" when you had to guess one of them**:

```sh
NEW="<owner>/<repository>"     # where the repository is now
OLD="<owner>/<repository>"     # where it was
```

- `NEW`: from the remote, it is already correct after a transfer (when it is not, see [1](#1-the-remote)):

  ```sh
  git remote get-url origin        # git@github.com:<owner>/<repository>.git
  ```

- `OLD`: from the user, or from what the files still say:

  ```sh
  grep -rIhoE --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=__linked \
    'github(usercontent)?\.com[/:][A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+' . | sort | uniq -c | sort -rn | head -n 20
  ```

  The name of the repository is usually the same in both, only the owner differs.

**The owners can be a prefix of each other** (`stopsopa` / `stopsopaorg`). So never search or
replace the owner alone, always `owner/repository`, and see [3](#3-replace) for the direction
in which a plain search lies.

## 1. The remote

```sh
git remote -v
```

Still the old url: `git remote set-url origin git@github.com:${NEW}.git` (keep the protocol it
had, ssh or https). GitHub redirects the old url, so it works without it, but only until a
new repository takes the old name.

## 2. Find every reference in the files

Skip what is generated or not of this project (`.git`, `node_modules`, build output, the
temporary directories of tests, directories of symlinks to other projects). First a count for
each file, to see the size of the work:

```sh
grep -rIl --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=__linked \
  --exclude-dir=target --exclude-dir=dist --exclude-dir=tmp \
  "${OLD}" . | xargs grep -c "${OLD}"
```

`--exclude-dir=.git` does not exclude `.github`: the workflows are searched, which is wanted.

Then look for the forms which the search above doesn't find. Each of them was either present
in gitz or is the usual place where such a name hides:

| Form | Example | Where |
|---|---|---|
| web and download urls | `github.com/OLD`, `.../releases/download/v1.0.0/file` | README, docs, Dockerfiles, workflows, install snippets |
| raw files | `raw.githubusercontent.com/OLD/main/file` | defaults in the source, `curl` lines in docs |
| api paths | `repos/OLD/actions/...`, `gh ... --repo OLD` | docs, scripts, instructions for agents |
| clone urls | `git@github.com:OLD.git`, `https://github.com/OLD.git` | docs, scripts, submodules (`.gitmodules`) |
| a bare `OLD` as an argument | `release_notes.sh v1.0.0 OLD dist` | scripts, task runners |
| GitHub Pages | `<old owner>.github.io/<repository>` | docs, `homepage` fields. **Not found by a search for `OLD`**: the owner and the repository are separated by `.github.io/` |
| container images | `ghcr.io/OLD` | Dockerfiles, workflows, compose files |
| manifests | `repository`, `homepage`, `bugs` | `package.json`, `Cargo.toml`, `pyproject.toml`, `go.mod` (see below) |
| badges | `img.shields.io/github/.../OLD`, `.../OLD/actions/workflows/x.yml/badge.svg` | README |
| the owner alone | `CODEOWNERS`, `FUNDING.yml`, `if: github.repository_owner == '<old owner>'` | `.github/` |
| in upper case or with another case | `Stopsopa/Gitz` | anywhere: run the search once more with `-i` |

Search for each row which can apply, e.g.:

```sh
grep -rIn --exclude-dir=.git --exclude-dir=node_modules -e "<old owner>\.github\.io" -e "ghcr\.io/<old owner>" -e "repository_owner" .
```

**What is NOT to be changed:** other repositories of the old owner which did not move (in
gitz: `stopsopa/encrypt`, `stopsopa/securenv` stayed while `stopsopa/gitz` moved). That is why
the pattern is always `owner/repository` and never the owner. When the user moved several
repositories, ask for the list: a link from this repository to another moved one has to
change too, a link to one which stayed must not.

A `go.mod` module path and anything else which is an **identifier other people import** is
not a link: changing it breaks whoever uses the old one. Ask before touching it.

## 3. Replace

One replacement over the files of the list from [2](#2-find-every-reference-in-the-files):

```sh
grep -rIl --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=__linked \
  --exclude-dir=target --exclude-dir=dist --exclude-dir=tmp \
  "${OLD}" . | xargs perl -pi -e 's{\Q'"${OLD}"'\E(?![A-Za-z0-9_-])}{'"${NEW}"'}g'
```

- the list goes through `xargs`: in zsh a variable with many file names is **one** argument
  (`perl -pi ... $FILES` fails with "Can't open ...: No such file or directory")
- `(?![A-Za-z0-9_-])`: `owner/repo` must not match inside `owner/repo-plugin`, another repository
- **when the old owner is a prefix of the new one** (`stopsopa` -> `stopsopaorg`) the
  replacement must not run twice: the new name is not matched by `owner/repository` (the `/`
  comes right after the owner), so it is safe, but check the diff for `orgorg`
- **when the new owner is a prefix of the old one** (`stopsopaorg` -> `stopsopa`) a search for
  what is left has to be for the old name only, and it is: `OLD` doesn't match `NEW`

Then check:

```sh
# 1. nothing left (also with -i)
grep -rIni --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=__linked "${OLD}" . | wc -l     # expect 0

# 2. the same number of lines added and removed: only names changed
git diff --stat | tail -n 1

# 3. read the changed lines of the code, not only of the docs
git diff -- src lib bin scripts .github | grep '^[+][^+]'
```

### What deserves a second look in the diff

- **Defaults compiled or built into the program.** In gitz: where `--update` looks for
  releases and where `init` downloads a template from. That is a change of behaviour, not of
  documentation: it decides the type of the commit ([6](#6-commit)). Programs released
  **before** the change keep the old urls forever and work only as long as GitHub redirects
  them ([7](#7-what-the-redirect-of-github-does-and-doesnt)). **A program which updates itself
  needs more than the replacement: [3a](#3a-a-program-which-updates-itself)**
- **Generated changelogs** (release-please, semantic-release): the old sections have links
  with the old name. Replace them too: these tools only add a new section on top, they don't
  rewrite the old ones. Compare links and commit links then point to the new place
- **Unit tests and shell tests which have the url as a string**: replaced by the same command,
  so they still agree with the source. Run them
- **Markers which are searched for later.** gitz's README has an install snippet which adds a
  line to `~/.zshrc` only when the comment `# gitz - https://github.com/OLD` is not there
  yet. With the new name in the snippet, a machine which has the old comment gets the line a
  second time. Harmless there, but tell the user about every such place
- **Checksums next to urls** (a Dockerfile with `ADD --checksum=...` and a release url): the
  files of a release don't change in a transfer, the hashes stay
- **Lines with a length limit** (a help page tested to be at most N characters wide): a
  longer owner makes the line longer
- **Encoded or binary-like content** (images pasted as text): the replacement must not have
  touched them. `git diff --stat` shows a file you did not expect

## 3a. A program which updates itself

When the program has a command which installs a newer release of itself (`tool --update`,
`self-update`), the url of the releases is **compiled into every binary which is already
installed**. Replacing the url in the source fixes nothing for those: a **new release has to
get out**, and the old binaries have to be able to reach it.

1. **Find the code** (search the source for `releases`, `latest`, `download`, `api.github.com`)
   and read how it finds the latest version and how it downloads.
2. **Test an old binary against the redirect, don't assume.** With a released binary, not a
   local build:

   ```sh
   tool --version
   tool --update --check        # or whatever only looks and installs nothing
   ```

   In gitz this was **broken by the transfer**. The binary asked
   `https://github.com/OLD/releases/latest` and read the tag from the target of that one
   redirect (`.../releases/tag/v1.0.0`). After the transfer there are two redirects in a row:

   ```text
   github.com/OLD/releases/latest   301 ->  github.com/NEW/releases/latest
   github.com/NEW/releases/latest   302 ->  github.com/NEW/releases/tag/v1.0.0
   ```

   so it got `.../NEW/releases/latest`, found no tag in it and stopped with
   `can't find out the latest release`. See it yourself:

   ```sh
   curl -sI "https://github.com/${OLD}/releases/latest" | grep -i '^HTTP\|^location'
   ```

   Downloads of a file (`curl -L .../releases/download/<tag>/<file>`) follow redirects and
   kept working: only "which one is the latest" was broken.
3. **The source**: the new url as the default (done by [3](#3-replace)), the unit tests of
   that code, the help text. Consider making the lookup follow redirects to the end (`curl
   -L` with `%{url_effective}` in place of `%{redirect_url}`), so the next move breaks nothing.
4. **Release it.** The commit is a `fix` ([6](#6-commit)), so a patch version gets out by the
   normal release flow of the repository. Don't invent another way to publish. Until that
   release exists, nothing is fixed for anybody.
5. **Give the users of old binaries the way over**, and write it where they look (README,
   the notes of the new release, [8](#8-report)). Whatever the program offers to name the
   place or the version by hand, for gitz:

   ```sh
   # the place given once by hand: the old binary finds the new release, which then knows the new place
   GITZ_RELEASES="https://github.com/NEW/releases" gitz --update

   # or: the version named, no lookup of "latest" is needed, the download follows the redirect
   gitz --update v1.0.1
   ```

   A program without such a variable or argument: the users install the new version again,
   the way the README describes the first install.
6. **Check after the release**, with the new binary: `tool --update --check` finds the latest
   release at the new place, with no variable defined.

## 4. Outside of the files: the releases online

The notes of every release on GitHub are text stored on GitHub, not in the repository. They
usually have the download commands (`curl .../OLD/releases/download/<tag>/<file>`) and the
links of the changelog. They are fixed one release at a time.

**This changes what is public. Do it when the user asked for it, otherwise ask first.**

```sh
WORK="<a temporary directory outside of the repository>"
mkdir -p "${WORK}" && cd "${WORK}"

# every release (not every tag has one)
gh release list --repo "${NEW}" --limit 1000 --json tagName -q '.[].tagName' > tags.txt

# 1. download the notes, keep the original, prepare the new text, count
while IFS= read -r TAG; do
  gh release view "${TAG}" --repo "${NEW}" --json body -q .body > "${TAG}.old.md"
  perl -pe 's{\Q'"${OLD}"'\E(?![A-Za-z0-9_-])}{'"${NEW}"'}g' "${TAG}.old.md" > "${TAG}.new.md"
  echo "${TAG}: $(grep -o "${OLD}" "${TAG}.old.md" | wc -l | tr -d ' ') place(s)"
done < tags.txt
```

Look at one `diff "<tag>.old.md" "<tag>.new.md"` before going on. Then:

```sh
# 2. write them, and read each one back
while IFS= read -r TAG; do
  if cmp -s "${TAG}.old.md" "${TAG}.new.md"; then
    echo "${TAG}: nothing to change"
  else
    gh release edit "${TAG}" --repo "${NEW}" --notes-file "${TAG}.new.md" > /dev/null
    BODY="$(gh release view "${TAG}" --repo "${NEW}" --json body -q .body)"
    echo "${TAG}: old left: $(grep -o "${OLD}" <<< "${BODY}" | wc -l | tr -d ' ')"
  fi
done < tags.txt

# 3. one download link of the new place really answers (200, after redirects to the storage)
curl -sIL -o /dev/null -w '%{http_code}\n' "https://github.com/${NEW}/releases/download/<tag>/<file>"
```

- `--notes-file` and not `--notes "..."`: the notes have backticks, quotes and dollar signs
- `gh release edit` with only the notes changes nothing else: the title, the tag, the files,
  "latest" and draft / prerelease stay
- the `*.old.md` files are the backup: tell the user where they are
- **Don't fix the files attached to a release.** A binary which has the old url compiled in,
  a `SHA256SUMS.txt`: they are what was released. Replacing them changes checksums which
  people have pinned

The same idea, each only when the repository has it and the user wants it: the description
and the homepage of the repository (`gh repo view --json description,homepageUrl`,
`gh repo edit --homepage ...`), the wiki, pinned issues, the text of open pull requests of a
release bot (the next run of the bot rewrites it).

## 5. What the transfer may have reset on GitHub

Not text, so no search finds it. Check when the repository has workflows:

- **secrets and variables of Actions**: repository secrets move with the repository,
  secrets of the old *organization* don't
- **Settings > Actions > General > Workflow permissions**, e.g. "Allow GitHub Actions to
  create and approve pull requests" (a release bot fails without it)
- **self-hosted runners**: a runner registered for the old owner is not a runner of the new one
- **GitHub Pages**: the address changes with the owner (`<owner>.github.io/<repository>`)
- **packages / container images** (`ghcr.io/<owner>/...`): they don't move with the repository
- branch protection, webhooks, deploy keys, installed GitHub Apps: look at them once

List what you found for the user, don't change settings on your own.

## 6. Commit

One commit for the files. The type follows what the change does for the users of the code,
not its size:

- a url the released program uses by default changed (where it updates from, what it
  downloads): `fix(...)`, a patch release, so that a new version with the right urls gets out
- only documentation, comments and examples: `docs(...)`
- nothing of it breaks existing usage: never a breaking change

The subject says the final state: `fix(update): point <program> to its new home github.com/NEW`.

The changes online ([4](#4-outside-of-the-files-the-releases-online)) are not in any commit:
say in the report which releases were edited.

## 7. What the redirect of GitHub does and doesn't

After a transfer GitHub redirects the old location: web pages, `git clone` / `fetch` / `push`,
`releases/download/...`, `releases/latest`, `raw.githubusercontent.com`, the api. That is why
nothing breaks on the day of the transfer and why this work is easy to forget.

- the redirect **ends when a repository with the old name is created under the old owner**
  (also a fork): then every old url points to that one. Tell the user not to create it, at
  least while old versions of the program are in use
- GitHub Pages and container images are **not** redirected
- a program released before the change keeps asking the old url: what it does there works
  only through the redirect, which is the reason to keep the old name free. And not all of it
  works: code which reads the target of **one** redirect (the tag behind `releases/latest`)
  now gets the redirect of the transfer instead, see [3a](#3a-a-program-which-updates-itself)

## 8. Report

At the end, in a few lines:

1. `OLD` -> `NEW`, how many places in how many files, and that a search for `OLD` finds nothing
2. the lines of code which changed behaviour (defaults), named with file and line
3. which releases were edited online, where the backup of their old notes is, and that a
   download link was checked
4. what was left alone on purpose: other repositories of the old owner, attached files of
   releases, identifiers other people import
5. what you could not check (tests not run, settings of GitHub not looked at) and the places
   of "a second look" which apply to this repository
6. everything of [5](#5-what-the-transfer-may-have-reset-on-github) which the user has to look at by hand

## Not part of this task

- the transfer itself, renaming the local directory, changing other repositories
- rewriting the history (old commit messages keep the old name)
- files attached to releases which are already out
