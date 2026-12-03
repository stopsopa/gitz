#
# Test 005: guards which look at what is stored: pre-commit, pre-push, gitz verify, the report after a pull.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/005/test.sh
#
# Ephemeral files (listed in tests/005/.gitignore): tmp/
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

REMOTE_BEFORE="$(git -C "${WORK}/remote.git" rev-parse main)"

# ---------- a listed file staged plain, around the filter ----------

# plumbing writes the staged version directly: the clean filter never sees it
COMMAND='cd "${WORK}/a" && ID="$(printf "PLAIN=1\n" | git hash-object -w --stdin)" && git update-index --cacheinfo "100644,${ID},.env" && kind a :.env && git commit -m "bypass" 2>&1 | has "gitz pre-commit: this commit: >.env< is on the list of gitz.sh but it is stored PLAIN" "git add --renormalize" "gitz pre-commit: the commit is stopped"; git log --format=%s -1'
EXPECTED_STDOUT="plain
gitz pre-commit: this commit: >.env< is on the list of gitz.sh but it is stored PLAIN
git add --renormalize
gitz pre-commit: the commit is stopped
secrets"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "plain version staged with plumbing: pre-commit stops the commit"

# the hook is skipped on purpose
COMMAND='cd "${WORK}/a" && git commit -q --no-verify -m "bypass" && kind a HEAD:.env && gitz verify 2>&1 | has "bypass: >.env< is on the list of gitz.sh but it is stored PLAIN" "how to fix it"'
EXPECTED_STDOUT="plain
bypass: >.env< is on the list of gitz.sh but it is stored PLAIN
how to fix it"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "git commit --no-verify gets it into a commit: gitz verify finds it, exit code 1"

COMMAND='cd "${WORK}/a" && git push 2>&1 | has "gitz pre-push: commit" "bypass: >.env< is on the list of gitz.sh but it is stored PLAIN" "gitz pre-push: the push is stopped, nothing was sent" "failed to push some refs"; [[ "$(git -C "${WORK}/remote.git" rev-parse main)" == "${REMOTE_BEFORE}" ]] && echo "remote not changed"'
EXPECTED_STDOUT="gitz pre-push: commit
bypass: >.env< is on the list of gitz.sh but it is stored PLAIN
gitz pre-push: the push is stopped, nothing was sent
failed to push some refs
remote not changed"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "pre-push stops the push, the remote is not changed"

# a later commit which repairs the file doesn't hide the plain one: every pushed commit is checked
COMMAND='cd "${WORK}/a" && git add --renormalize -- .env && kind a :.env && git commit -q -m "repair" 2>&1 && gitz verify && git push 2>&1 | has "bypass: >.env< is on the list of gitz.sh but it is stored PLAIN" "the push is stopped"'
EXPECTED_STDOUT="lines
gitz: committed encrypted: .env
gitz verify: ok, 1 commit(s) checked, no listed file is stored plain (2 encrypted file version(s))
bypass: >.env< is on the list of gitz.sh but it is stored PLAIN
the push is stopped"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "git add --renormalize repairs the last commit, but the plain commit below it still stops the push"

# the fix of the plan: the plain commit must not exist in what is pushed
COMMAND='cd "${WORK}/a" && git reset -q --soft "${REMOTE_BEFORE}" && git commit -q -m "edit" 2>&1; gitz verify "origin/main..HEAD" && git push -q 2>&1; kind remote.git main:.env'
EXPECTED_STDOUT="gitz: committed encrypted: .env
gitz verify: ok, 1 commit(s) checked, no listed file is stored plain (2 encrypted file version(s))
gitz: pushed encrypted: .env, secrets/token.txt
lines"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "with the plain commit gone the push goes through"

# ---------- the key at push time ----------

COMMAND='cd "${WORK}/a" && printf "A=1\nB=2\n" > .env && git commit -q -am "edit 2" 2>&1 && key_unload 1 && git push 2>&1 | has "gitz pre-push: the key of gitz doesn'"'"'t work" "ssh-add \"${WORK}/keys/key1\"" "the push is stopped"; key_load 1; git push -q 2>&1'
EXPECTED_STDOUT="gitz: committed encrypted: .env
gitz pre-push: the key of gitz doesn't work
ssh-add \"${WORK}/keys/key1\"
the push is stopped
gitz: pushed encrypted: .env, secrets/token.txt"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "key not in the agent at push time: the push is stopped with the ssh-add to run"

# ---------- a new file next to listed ones ----------

COMMAND='cd "${WORK}/a" && printf "another\n" > secrets/other.txt && echo "x" > plain.txt && git add secrets/other.txt plain.txt && git commit -m "new files" 2>&1 | grep "gitz warning"; kind a HEAD:secrets/other.txt; git push -q 2>&1'
EXPECTED_STDOUT="gitz warning: new file(s) next to encrypted ones are committed PLAIN: secrets/other.txt
plain
gitz: pushed encrypted: .env, secrets/token.txt"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a new file in a directory with listed files: committed, with a warning (a file somewhere else: no warning)"

# ---------- a clone where gitz init was never run ----------

git clone -q "${WORK}/remote.git" "${WORK}/b" || fail "git clone failed"

# no filter, no hook there: the listed file is replaced with a plain one and pushed
COMMAND='cd "${WORK}/b" && printf "LEAKED=1\n" > .env && git commit -q -am "from a clone without gitz init" && git push -q 2>&1; kind remote.git main:.env'
EXPECTED_STDOUT="plain"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a clone without gitz init can push a listed file plain: nothing local can stop it"

# what CI runs: no key, no agent, no gitz init
COMMAND='cd "${WORK}/b" && SSH_AUTH_SOCK= GITZ_SSH_KEY= gitz verify 2>&1 | has "from a clone without gitz init: >.env< is on the list of gitz.sh but it is stored PLAIN"'
EXPECTED_STDOUT="from a clone without gitz init: >.env< is on the list of gitz.sh but it is stored PLAIN"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "gitz verify (CI: no key, no agent) fails for that commit"

COMMAND='cd "${WORK}/a" && git pull 2>&1 | has "gitz: the commit which is checked out: >.env< is on the list of gitz.sh but it is stored PLAIN" "gitz: A LISTED FILE CAME PLAIN"'
EXPECTED_STDOUT="gitz: the commit which is checked out: >.env< is on the list of gitz.sh but it is stored PLAIN
gitz: A LISTED FILE CAME PLAIN"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the next pull in a clone with gitz says loudly that a listed file came plain"

# the repair in a clone with gitz: the filter encrypts it again
COMMAND='cd "${WORK}/a" && git add --renormalize -- .env && git commit -q -m "encrypt .env again" 2>&1 && git push -q 2>&1; kind remote.git main:.env; gitz verify'
EXPECTED_STDOUT="gitz: committed encrypted: .env
gitz: pushed encrypted: .env, secrets/token.txt
lines
gitz verify: ok, 1 commit(s) checked, no listed file is stored plain (2 encrypted file version(s))"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "repair: git add --renormalize, commit, push: encrypted on the remote again"

# ---------- .git/info/attributes deleted: git doesn't call the filter any more ----------

COMMAND='cd "${WORK}/a" && rm .git/info/attributes && printf "A=1\nB=3\n" > .env && git add .env && kind a :.env && git commit -m "no filter" 2>&1 | has ">.env< is on the list of gitz.sh but it is stored PLAIN" "the filter of gitz is not set up in this clone any more" "gitz init" "the commit is stopped"; gitz status | has "FAIL filters: not set up in this clone" "no block of gitz: git doesn'"'"'t call the filter  ->  gitz init" "filter=unspecified diff=unspecified merge=unspecified   NOT ENCRYPTED by git add  ->  gitz init"'
EXPECTED_STDOUT="plain
>.env< is on the list of gitz.sh but it is stored PLAIN
the filter of gitz is not set up in this clone any more
gitz init
the commit is stopped
FAIL filters: not set up in this clone
no block of gitz: git doesn't call the filter  ->  gitz init
filter=unspecified diff=unspecified merge=unspecified   NOT ENCRYPTED by git add  ->  gitz init"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test ".git/info/attributes deleted: git add stages plain, pre-commit stops the commit and says gitz init"

COMMAND='cd "${WORK}/a" && gitz init | has ".git/info/attributes updated" && git add --renormalize -- .env && kind a :.env && git commit -q -m "edit 3" 2>&1 && git push -q 2>&1; kind remote.git main:.env'
EXPECTED_STDOUT=".git/info/attributes updated
lines
gitz: committed encrypted: .env
gitz: pushed encrypted: .env, secrets/token.txt
lines"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz init puts it back, git add --renormalize stages the file encrypted again"

COMMAND='cd "${WORK}/a" && gitz verify nonsense 2>&1; gitz verify --all 2>&1'
EXPECTED_STDOUT="gitz error: >nonsense< is not a commit
gitz error: usage: gitz verify [<commit or range>...]   (got >--all<)"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "gitz verify: wrong arguments"
