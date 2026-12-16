# Test 008: `gitz init` in detail

`gitz init` writes only into `.git` of the repository it is run in. This test checks the
situations in which that is not straightforward.

- **A hook which was already there** (`pre-commit`): it is kept as `pre-commit.pre-gitz` and
  the hook of gitz calls it first. Both run on a commit, and the old one can still stop it.
- **gitz is not installed** (PATH without it): the `pre-commit` hook stops the commit and
  says that `gitz` was not found; `gitz init` started by its full path refuses, because git
  starts the filter and the hooks by the name `gitz`.
- **`core.hooksPath`**: the hooks go where git looks for them. `gitz status` warns that it
  is set (exit code not changed by it), and fails when the hooks are not in that directory.
- **Another filter in the repository** (a file with `filter=lfs`): init stops, because
  `* filter=gitz` would take that file away from its filter. Nothing is written.
- **The template** of `gitz.sh`: a source which can't be read fails (no `gitz.sh` is left
  behind), a template which is not a list is refused, an own one (`GITZ_TEMPLATE`) is used,
  and `gitz.template.sh` of this repository (what GitHub serves) is a valid empty list.
- **`gitz add` without `gitz init`**, from a subdirectory: it does the init first; paths
  given to `add`, `remove` are relative to the current directory, the list has them
  relative to the root.
- **A file name with a quote, a dollar sign, brackets, a star and spaces**: it is written to
  `gitz.sh` so that it reads back the same, matched exactly by `.git/info/attributes`
  (encrypted, readable diff).
