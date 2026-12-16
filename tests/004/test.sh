#
# Test 004: guards on the level of the filter: a misconfigured gitz stops git, a listed file never goes plain.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/004/test.sh
#
# Ephemeral files (listed in tests/004/.gitignore): tmp/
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
new_repo a

(
  cd "${WORK}/a"
  printf 'A=1\n' > .env
  mkdir -p secrets
  printf 'token\n' > secrets/token.txt
  gitz init > /dev/null
  gitz add .env secrets/token.txt > /dev/null && git add gitz.sh .env secrets/token.txt
  git commit -q -m "secrets" 2> /dev/null
  git push -q -u origin main 2> /dev/null
) || fail "setup of repository a failed"

STAGED_ENV="$(git -C "${WORK}/a" rev-parse :.env)"

# ---------- the key is not in the agent ----------

# git compares the listed files by their date only (a fresh one is read again, through the filter)
function settle {
  (
    cd "${WORK}/a"
    touch -t 202601010000 .env secrets/*
    git update-index -q --refresh
  ) || fail "settle failed"
}

settle
key_unload 1

# a file which is not listed has nothing to do with the key
COMMAND='cd "${WORK}/a" && echo "more" >> README.md && git add README.md 2>&1 && git commit -q -m "readme without the key" 2>&1 && git log --format=%s -1 && kind a HEAD:README.md'
EXPECTED_STDOUT="readme without the key
plain"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "key not in the agent: a file which is not listed can be added and committed"

COMMAND='cd "${WORK}/a" && cp README.md "${WORK}/readme.before" && echo "to discard" >> README.md && git restore README.md 2>&1 && cmp README.md "${WORK}/readme.before" && echo "restored"'
EXPECTED_STDOUT="restored"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "key not in the agent: git restore of a file which is not listed works, the file is not lost"

# staged with the key, the key is gone before the commit
key_load 1
printf 'A=7\n' > "${WORK}/a/.env"
git -C "${WORK}/a" add .env
settle
key_unload 1

COMMAND='cd "${WORK}/a" && git commit -q -m "x" 2>&1 | has "the key of gitz doesn'"'"'t work" "the commit is stopped"; git log --format=%s -1'
EXPECTED_STDOUT="the key of gitz doesn't work
the commit is stopped
readme without the key"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "key not in the agent: a commit with a listed file is stopped by pre-commit"

key_load 1
git -C "${WORK}/a" reset -q --hard
settle
key_unload 1

COMMAND='cd "${WORK}/a" && printf "A=1\nB=2\n" > .env && git add .env 2>&1 | has "has to be loaded in the ssh-agent" "ssh-add \"${WORK}/keys/key1\"" "fatal: .env: clean filter '"'"'gitz'"'"' failed"; [[ "$(git rev-parse :.env)" == "${STAGED_ENV}" ]] && echo "staged version not changed"'
EXPECTED_STDOUT="has to be loaded in the ssh-agent
ssh-add \"${WORK}/keys/key1\"
fatal: .env: clean filter 'gitz' failed
staged version not changed"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "key not in the agent: git add of a listed file fails, nothing is staged"

COMMAND='cd "${WORK}/a" && git commit -q -am "x" 2>&1 | has "has to be loaded in the ssh-agent" "clean filter '"'"'gitz'"'"' failed"; git log --format=%s -1'
EXPECTED_STDOUT="has to be loaded in the ssh-agent
clean filter 'gitz' failed
readme without the key"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "key not in the agent: git commit -a fails, no commit is made"

COMMAND='cd "${WORK}/a" && rm .env && git checkout .env 2>&1 | has "has to be loaded in the ssh-agent" "smudge filter"; [[ -e .env ]] || echo "no .env was written"'
EXPECTED_STDOUT="has to be loaded in the ssh-agent
smudge filter
no .env was written"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "key not in the agent: git checkout of a listed file fails, no encrypted file is written instead"

# ---------- GITZ_SSH_KEY is not defined ----------

key_load 1

COMMAND='cd "${WORK}/a" && printf "A=2\n" > .env && GITZ_SSH_KEY= git add .env 2>&1 | has "env var GITZ_SSH_KEY is not defined" "fatal: .env: clean filter '"'"'gitz'"'"' failed"'
EXPECTED_STDOUT="env var GITZ_SSH_KEY is not defined
fatal: .env: clean filter 'gitz' failed"
EXPECTED_STDERR=""
EXPECTED_CODE="128"
test "GITZ_SSH_KEY not defined: git add of a listed file fails"

COMMAND='cd "${WORK}/a" && echo "more" >> README.md && GITZ_SSH_KEY= git add README.md 2>&1 && echo "added"'
EXPECTED_STDOUT="added"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "GITZ_SSH_KEY not defined: git add of a file which is not listed works"

# everything in order again: the same commands work
COMMAND='cd "${WORK}/a" && git checkout .env 2>&1 && cat .env && git add README.md && git commit -q -m "readme" 2>&1 && git status --short && echo "clean"'
EXPECTED_STDOUT="Updated 1 path from the index
A=1
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "with the key back everything works"

# ---------- a broken gitz.sh ----------

cp "${WORK}/a/gitz.sh" "${WORK}/gitz.sh.good"

COMMAND='cd "${WORK}/a" && sed -i.bak "s|\"\.env\"|\"\${HOME}/.env\"|" gitz.sh && rm gitz.sh.bak && echo "x" >> README.md && git add README.md 2>&1 | has "gitz.sh: line" "variables and commands (>\$<) are not supported" "clean filter '"'"'gitz'"'"' failed"'
EXPECTED_STDOUT="gitz.sh: line
variables and commands (>\$<) are not supported
clean filter 'gitz' failed"
EXPECTED_STDERR=""
EXPECTED_CODE="128"
test "broken gitz.sh (a variable in the list): git add fails with the line and the reason"

COMMAND='cd "${WORK}/a" && printf "GITZ_LIST=(\n    \"secrets\"\n)\n" > gitz.sh && git add README.md 2>&1 | has ">secrets< is a directory: only files can be listed"'
EXPECTED_STDOUT=">secrets< is a directory: only files can be listed"
EXPECTED_STDERR=""
EXPECTED_CODE="128"
test "a directory on the list: git add fails"

# gitz.sh itself can always be staged: that is how it is repaired
COMMAND='cd "${WORK}/a" && cp "${WORK}/gitz.sh.good" gitz.sh && git add gitz.sh README.md && git commit -q -m "readme 2" 2>&1 && git status --short && echo "clean"'
EXPECTED_STDOUT="clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz.sh repaired: everything works again"

# ---------- a file which is stored encrypted leaves the list ----------

COMMAND='cd "${WORK}/a" && grep -v "secrets/token.txt" gitz.sh > gitz.sh.new && mv gitz.sh.new gitz.sh && printf "token changed\n" > secrets/token.txt && git add secrets/token.txt 2>&1 | has ">secrets/token.txt< is stored encrypted, but it is not on the list of gitz.sh: refusing to store it plain" "gitz add \"secrets/token.txt\"" "gitz remove \"secrets/token.txt\""; kind a :secrets/token.txt'
EXPECTED_STDOUT=">secrets/token.txt< is stored encrypted, but it is not on the list of gitz.sh: refusing to store it plain
gitz add \"secrets/token.txt\"
gitz remove \"secrets/token.txt\"
lines"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "line deleted from gitz.sh by hand: the filter refuses to store the file plain"

COMMAND='cd "${WORK}/a" && git commit -q -am "x" 2>&1 | has "refusing to store it plain"; git log --format=%s -1; kind a HEAD:secrets/token.txt'
EXPECTED_STDOUT="refusing to store it plain
readme 2
lines"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the same for git commit -a: no commit"

# the way which is allowed: gitz remove
COMMAND='cd "${WORK}/a" && cp "${WORK}/gitz.sh.good" gitz.sh && gitz remove secrets/token.txt && kind a :secrets/token.txt && git status --short && git add gitz.sh secrets/token.txt && kind a :secrets/token.txt && git commit -q -m "token plain" 2>&1; kind a HEAD:secrets/token.txt; stored a HEAD:secrets/token.txt; grep -c token.txt gitz.sh'
EXPECTED_STDOUT=".git/info/attributes updated (\"* filter=gitz\" and the listed files)
removed from gitz.sh: secrets/token.txt
nothing was staged, that is yours to do: git add gitz.sh and the removed files (git stores them PLAIN from that commit on, the older commits keep the encrypted versions)
lines
 M gitz.sh
 M secrets/token.txt
plain
plain
token changed
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "gitz remove: only gitz.sh is changed, the staged version stays encrypted; git add then stores the file plain"

# and back: the history keeps the plain version, add says so
COMMAND='cd "${WORK}/a" && gitz add secrets/token.txt | has "added to gitz.sh: secrets/token.txt" "warning: already committed PLAIN before, and it stays in the history of git: secrets/token.txt"; kind a :secrets/token.txt; git status --short; git add gitz.sh secrets/token.txt && kind a :secrets/token.txt; git commit -q -m "token encrypted again" 2>&1'
EXPECTED_STDOUT="added to gitz.sh: secrets/token.txt
warning: already committed PLAIN before, and it stays in the history of git: secrets/token.txt
plain
 M gitz.sh
 M secrets/token.txt
lines
gitz: committed encrypted: secrets/token.txt"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz add of a file which git already has plain: a warning, git status shows it as modified, git add stages it encrypted"

# ---------- a listed file is renamed ----------

COMMAND='cd "${WORK}/a" && git mv secrets/token.txt secrets/renamed.txt && echo "more" >> secrets/renamed.txt && git add secrets/renamed.txt 2>&1 | has ">secrets/renamed.txt< is stored encrypted, but it is not on the list of gitz.sh: refusing to store it plain"; kind a :secrets/renamed.txt'
EXPECTED_STDOUT=">secrets/renamed.txt< is stored encrypted, but it is not on the list of gitz.sh: refusing to store it plain
lines"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "renamed file: the filter refuses to store the new path plain"

# The hook is asked directly: "git commit" itself may look at the working directory first and
# then already the filter stops it (exit code 128), depending on timestamps. See the next test.
COMMAND='cd "${WORK}/a" && gitz hook pre-commit 2>&1 | has ">secrets/token.txt< is on the list of gitz.sh but it is not in the commit" "the commit is stopped"'
EXPECTED_STDOUT=">secrets/token.txt< is on the list of gitz.sh but it is not in the commit
the commit is stopped"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "renamed file: the pre-commit hook stops, the old path is listed but gone"

# whichever of the two guards git reaches first (the filter or the hook): no commit
COMMAND='cd "${WORK}/a" && git commit -m "rename" > /dev/null 2>&1; [[ "${?}" != "0" ]] && echo "git commit failed"; git log --format=%s -1'
EXPECTED_STDOUT="git commit failed
token encrypted again"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "renamed file: git commit is stopped, no commit is made"

COMMAND='cd "${WORK}/a" && gitz add secrets/renamed.txt > /dev/null && gitz remove secrets/token.txt && git add gitz.sh secrets/renamed.txt && git commit -q -m "rename" 2>&1 && kind a HEAD:secrets/renamed.txt && cat secrets/renamed.txt && git status --short && echo "clean"'
EXPECTED_STDOUT=".git/info/attributes updated (\"* filter=gitz\" and the listed files)
removed from gitz.sh (the file doesn't exist): secrets/token.txt
nothing was staged, that is yours to do: git add gitz.sh and the removed files (git stores them PLAIN from that commit on, the older commits keep the encrypted versions)
gitz: committed encrypted: secrets/renamed.txt
lines
token changed
more
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the rename done right: gitz add the new path, gitz remove the old one"

COMMAND='cd "${WORK}/a" && git push -q 2>&1; kind remote.git main:secrets/renamed.txt; kind remote.git main:.env; gitz verify "origin/main~3..origin/main"'
EXPECTED_STDOUT="gitz: pushed encrypted: .env, secrets/renamed.txt, secrets/token.txt
lines
lines
gitz verify: ok, 3 commit(s) checked, no listed file is stored plain (5 encrypted file version(s))"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "after all of it the remote stores the listed files encrypted"

# ---------- nothing listed: gitz stays out of the way ----------

new_repo c

COMMAND='cd "${WORK}/c" && gitz init > /dev/null && key_unload 1 && echo "x" > file.txt && GITZ_SSH_KEY= git add file.txt gitz.sh && GITZ_SSH_KEY= git commit -q -m "no secrets" 2>&1 && kind c HEAD:file.txt && git status --short && echo "clean"'
EXPECTED_STDOUT="plain
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "an empty list: git works without any key"
