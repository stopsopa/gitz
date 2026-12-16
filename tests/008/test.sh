#
# Test 008: gitz init in detail: hooks which were there, another filter, gitz not in PATH, the template, add without init.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/008/test.sh
#
# Ephemeral files (listed in tests/008/.gitignore): tmp/
#

_SHELL="$(ps -p $$ -o comm=)"; # bash || sh || zsh
_SHELL="$(basename ${_SHELL//-/})"
case ${_SHELL} in
  zsh)
    _DIR="$( cd "$( dirname "${(%):-%x}" )" && pwd -P )"
    ;;
  sh)
    _DIR="$( cd "$( dirname "${0}" )" && pwd -P )"
    ;;
  *)
    _DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd -P )"
    ;;
esac

# the test library (function "test"), then the shared setup of the tests of this project
source "${_DIR}/../../bash/test.sh" "${0}"
source "${_DIR}/../_lib.sh"

key_load 1
new_remote

# ---------- a hook which was there before ----------

new_repo a
cat <<'EEE' > "${WORK}/a/.git/hooks/pre-commit"
#!/bin/sh
echo "own pre-commit hook was called"
if [ -f stop-the-commit ]; then
  echo "own pre-commit hook says no"
  exit 1
fi
EEE
chmod 755 "${WORK}/a/.git/hooks/pre-commit"

COMMAND='cd "${WORK}/a" && gitz init | has "hooks installed" "the hook pre-commit which was there is kept as pre-commit.pre-gitz and is called first" && ls .git/hooks | grep -v sample'
EXPECTED_STDOUT="hooks installed
the hook pre-commit which was there is kept as pre-commit.pre-gitz and is called first
post-checkout
post-merge
pre-commit
pre-commit.pre-gitz
pre-push"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "init keeps a hook which was there: renamed to pre-commit.pre-gitz"

COMMAND='cd "${WORK}/a" && printf "A=1\n" > .env && gitz add .env > /dev/null && git add gitz.sh .env && git commit -q -m "secrets" 2>&1'
EXPECTED_STDOUT="own pre-commit hook was called
gitz: committed encrypted: .env"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "both hooks run: the old one first, then gitz"

COMMAND='cd "${WORK}/a" && touch stop-the-commit && echo "x" >> README.md && git commit -q -am "x" 2>&1; git log --format=%s -1; rm stop-the-commit'
EXPECTED_STDOUT="own pre-commit hook was called
own pre-commit hook says no
secrets"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the old hook can still stop the commit"

# ---------- the hook without gitz ----------

# PATH without every directory which has a gitz in it (the compiled one, and one which may be
# installed on this machine, e.g. ~/.gitz): what a machine without gitz installed has
PATH_WITHOUT=""
while IFS= read -r PATH_DIR; do
  if [[ -n "${PATH_DIR}" && ! -e "${PATH_DIR}/gitz" ]]; then
    PATH_WITHOUT="${PATH_WITHOUT}${PATH_DIR}:"
  fi
done <<< "$(echo "${PATH}" | tr ':' '\n')"

COMMAND='cd "${WORK}/a" && PATH="${PATH_WITHOUT}" git -c filter.gitz.process= -c filter.gitz.clean=cat -c filter.gitz.required=false commit -q -m "x" 2>&1 | has "gitz hook pre-commit: command >gitz< not found in PATH"; git log --format=%s -1'
EXPECTED_STDOUT="gitz hook pre-commit: command >gitz< not found in PATH
secrets"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz not installed: the pre-commit hook stops the commit and says why"

COMMAND='cd "${WORK}/a" && PATH="${PATH_WITHOUT}" "${BIN}" init 2>&1 | has "command >gitz< is not found in PATH: git starts gitz by that name"'
EXPECTED_STDOUT="command >gitz< is not found in PATH: git starts gitz by that name"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "gitz init started by its path, gitz not in PATH: refused"

# ---------- core.hooksPath ----------

new_repo h
mkdir -p "${WORK}/h/.myhooks"
git -C "${WORK}/h" config core.hooksPath .myhooks

COMMAND='cd "${WORK}/h" && gitz init > /dev/null && ls .myhooks && gitz status | has "ok   hooks: pre-commit, pre-push, post-checkout, post-merge"'
EXPECTED_STDOUT="post-checkout
post-merge
pre-commit
pre-push
ok   hooks: pre-commit, pre-push, post-checkout, post-merge"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "core.hooksPath: the hooks are installed where git looks for them"

COMMAND='cd "${WORK}/h" && gitz status | grep "core.hooksPath"; gitz status > /dev/null; echo "exit code: ${?}"'
EXPECTED_STDOUT="warn core.hooksPath is set to >.myhooks< (in .git/config): git takes the hooks from there, not from .git/hooks
exit code: 0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "core.hooksPath is set: gitz status warns, the exit code stays 0"

COMMAND='cd "${WORK}/h" && git config core.hooksPath .not-there && gitz status | has "FAIL hooks: missing pre-commit, pre-push, post-checkout, post-merge" "warn core.hooksPath is set to >.not-there<"; gitz status > /dev/null; echo "exit code: ${?}"'
EXPECTED_STDOUT="FAIL hooks: missing pre-commit, pre-push, post-checkout, post-merge
warn core.hooksPath is set to >.not-there<
exit code: 1"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "core.hooksPath is a directory which doesn't exist: gitz status fails and warns"

COMMAND='cd "${WORK}/h" && git config --unset core.hooksPath && gitz status | grep "core.hooksPath"'
EXPECTED_STDOUT=""
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "core.hooksPath is not set: gitz status doesn't mention it"

# ---------- another filter in the repository ----------

new_repo l
(
  cd "${WORK}/l"
  printf '*.big filter=lfs\n' > .gitattributes
  echo "big" > file.big
  git add .gitattributes file.big
  git commit -q -m "a file with another filter"
) || fail "setup of repository l failed"

COMMAND='cd "${WORK}/l" && gitz init 2>&1 | has "this repository uses another filter of git for 1 file(s): file.big (filter=lfs)" "gitz can'"'"'t be used here"; [[ -e gitz.sh ]] || echo "no gitz.sh"; [[ -e .git/info/attributes ]] || echo "no .git/info/attributes"; git config --local --get filter.gitz.process'
EXPECTED_STDOUT="this repository uses another filter of git for 1 file(s): file.big (filter=lfs)
gitz can't be used here
no gitz.sh
no .git/info/attributes"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "a repository which uses another filter (git-lfs): init stops, nothing is written"

# ---------- the template ----------

new_repo t

COMMAND='cd "${WORK}/t" && GITZ_TEMPLATE="${WORK}/no-such-template.sh" gitz init 2>&1 | has "can'"'"'t get the template of gitz.sh from >${WORK}/no-such-template.sh<" "GITZ_TEMPLATE can name another url or a local file"; [[ -e gitz.sh ]] || echo "no gitz.sh"'
EXPECTED_STDOUT="can't get the template of gitz.sh from >${WORK}/no-such-template.sh<
GITZ_TEMPLATE can name another url or a local file
no gitz.sh"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the template can't be read: init fails, no gitz.sh"

printf '# my own template\nGITZ_LIST=(\n)\n' > "${WORK}/template.sh"
printf 'echo "not a list"\n' > "${WORK}/template-broken.sh"

COMMAND='cd "${WORK}/t" && GITZ_TEMPLATE="${WORK}/template-broken.sh" gitz init 2>&1 | has "is not a valid gitz.sh: there is no line >GITZ_LIST=(<"; GITZ_TEMPLATE="${WORK}/template.sh" gitz init | has "created gitz.sh"; head -n 1 gitz.sh'
EXPECTED_STDOUT="is not a valid gitz.sh: there is no line >GITZ_LIST=(<
created gitz.sh
# my own template"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "GITZ_TEMPLATE: a template which is not a list is refused, an own one is used"

# the template of the repository is what a release serves from GitHub: it has to be a valid, empty list
COMMAND='cd "${WORK}" && git init -q -b main tpl && cd tpl && gitz init | has "created gitz.sh" && cmp gitz.sh "${_ROOT}/gitz.template.sh" && echo "the template of the repository" && gitz status | has "gitz.sh: 0 file(s) listed"'
EXPECTED_STDOUT="created gitz.sh
the template of the repository
gitz.sh: 0 file(s) listed"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz.template.sh of this repository is a valid empty list"

# ---------- gitz add without gitz init ----------

new_repo n

COMMAND='cd "${WORK}/n" && mkdir -p sub/deep && printf "S=1\n" > sub/deep/secret.txt && cd sub && gitz add deep/secret.txt && cd .. && git add gitz.sh sub && kind n :sub/deep/secret.txt && git commit -q -m "s" 2>&1'
EXPECTED_STDOUT="created gitz.sh (the list of encrypted files)
filter, diff and merge of gitz defined in .git/config
.git/info/attributes updated (\"* filter=gitz\" and the listed files)
hooks installed: pre-commit, pre-push, post-checkout, post-merge
added to gitz.sh: sub/deep/secret.txt
nothing was staged, that is yours to do: git add gitz.sh and the added files (git encrypts a listed file when it is staged)
lines
gitz: committed encrypted: sub/deep/secret.txt"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz add in a repository without gitz init (from a subdirectory): it does the init first"

COMMAND='cd "${WORK}/n/sub/deep" && gitz status | has "ok   gitz.sh: 1 file(s) listed" "sub/deep/secret.txt" && gitz remove secret.txt | has "removed from gitz.sh: sub/deep/secret.txt"'
EXPECTED_STDOUT="ok   gitz.sh: 1 file(s) listed
sub/deep/secret.txt
removed from gitz.sh: sub/deep/secret.txt"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "status and remove from a subdirectory: paths are relative to the current directory"

# ---------- special characters in a file name ----------

new_repo s

COMMAND='cd "${WORK}/s" && printf "a\n" > "we\"ird \$name [1]*.txt" && gitz add "we\"ird \$name [1]*.txt" > /dev/null && git add -A && sed -n "/^GITZ_LIST=(/,/^)/p" gitz.sh && kind s ":we\"ird \$name [1]*.txt" && git commit -q -m "weird" 2>&1 && git status --short && echo "clean" && printf "b\n" >> "we\"ird \$name [1]*.txt" && git diff | grep "^[-+][ab]$"'
EXPECTED_STDOUT='GITZ_LIST=(
    "we\"ird \$name [1]*.txt"
)
lines
gitz: committed encrypted: we"ird $name [1]*.txt
clean
+b'
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a file name with a quote, a dollar, brackets, a star and spaces: listed, encrypted, diffed"
