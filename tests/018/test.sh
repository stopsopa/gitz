#
# Test 018: GITZ_ENV is automatic: git commit encrypts, git pull and checkout decrypt (the hooks).
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/018/test.sh
#
# Ephemeral files (listed in tests/018/.gitignore): tmp/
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

# repository a: one pair, the plain file ignored by git. "gitz encrypt" is never run in this test
(
  cd "${WORK}/a" || exit 1
  gitz init > /dev/null || exit 1
  # the template came with an empty GITZ_ENV=( ): it is replaced
  sed -i.bak '/^GITZ_ENV=(/,/^)/d' gitz.sh && rm gitz.sh.bak
  cat <<'EEE' >> gitz.sh

GITZ_ENV=(
    ".env::.env.enc"
)
EEE
  cat <<'EEE' > .env
ENCODEMASK="/^SECRET_/"
HOST=localhost
SECRET_TOKEN="token 1"
EEE
  echo "/.env" > .gitignore
) || fail "can't prepare repository a"

function shape {
  sed -E 's#securenv:[A-Za-z0-9+/=]+#securenv:<...>#g' "${@}"
}

# ---------- git commit encrypts ----------

COMMAND='cd "${WORK}/a" && git add gitz.sh .gitignore && git commit -q -m "pair" 2>&1; git show --name-only --format= HEAD; stored a HEAD:.env.enc | shape; git status --short && echo "clean"'
EXPECTED_STDOUT='gitz: encrypted and added to this commit: .env -> .env.enc
.env.enc
.gitignore
gitz.sh
ENCODEMASK="/^SECRET_/"
HOST=localhost
SECRET_TOKEN="securenv:<...>"
clean'
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the first commit after the pair was listed: .env.enc is created from .env and is part of that commit, nobody ran gitz encrypt"

git -C "${WORK}/a" tag v1

key_unload 1

COMMAND='cd "${WORK}/a" && echo "x" > other.txt && git add other.txt && git commit -q -m "other" 2>&1; echo "exit code: ${?}"; git show --name-only --format= HEAD'
EXPECTED_STDOUT="exit code: 0
other.txt"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a commit of something else, .env not changed: nothing is said, and the key is not even needed (it is not in the agent here)"

sed -i.bak 's/token 1/token 2/' "${WORK}/a/.env" && rm "${WORK}/a/.env.bak"

COMMAND='cd "${WORK}/a" && echo "y" >> other.txt && git commit -q -a -m "token 2" 2>&1 | has "gitz pre-commit: GITZ_ENV:" "has to be loaded in the ssh-agent" "gitz pre-commit: the commit is stopped" "git commit --no-verify"; git log --oneline | wc -l | tr -d " "'
EXPECTED_STDOUT="gitz pre-commit: GITZ_ENV:
has to be loaded in the ssh-agent
gitz pre-commit: the commit is stopped
git commit --no-verify
3"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test ".env changed and the key is not in the agent: the commit is stopped (it would go out with an old .env.enc), and it says how to commit anyway"

key_load 1

COMMAND='cd "${WORK}/a" && git commit -q -a -m "token 2" 2>&1; git show --name-only --format= HEAD; git status --short && echo "clean"; gitz status | grep -A 1 "^GITZ_ENV" | tail -n 1'
EXPECTED_STDOUT="gitz: encrypted and added to this commit: .env -> .env.enc
.env.enc
other.txt
clean
    .env -> .env.enc   in sync"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "with the key: git commit -a encrypts the changed .env, the new .env.enc is in that commit"

git -C "${WORK}/a" tag v2
sed -i.bak 's/token 2/token 3/' "${WORK}/a/.env" && rm "${WORK}/a/.env.bak"

# Nothing which git tracks changed, only the ignored .env. git decides "is there anything to
# commit" before it looks at what the hook staged: the first commit ends with "nothing to commit"
# and .env.enc staged, the second one takes it. gitz says so
COMMAND='cd "${WORK}/a" && git commit -q -m "token 3" 2>&1 | has "gitz: encrypted and added to this commit: .env -> .env.enc" "gitz note: nothing else is staged" "run the same git commit once more" "nothing to commit"; echo "exit code of the first git commit: ${PIPESTATUS[0]}"; git status --short; git commit -q -m "token 3" 2>&1; git show --name-only --format= HEAD; git status --short && echo "clean"'
EXPECTED_STDOUT="gitz: encrypted and added to this commit: .env -> .env.enc
gitz note: nothing else is staged
run the same git commit once more
nothing to commit
exit code of the first git commit: 1
M  .env.enc
.env.enc
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "only .env changed, nothing else in the commit: git says nothing to commit, .env.enc is staged and gitz says to commit once more; the second commit takes it"

# gitz encrypt by hand and no git add: the commit takes it too
sed -i.bak 's/token 3/token 4/' "${WORK}/a/.env" && rm "${WORK}/a/.env.bak"

COMMAND='cd "${WORK}/a" && echo "w" >> other.txt && git add other.txt && gitz encrypt && git commit -q -m "token 4" 2>&1; git show --name-only --format= HEAD'
EXPECTED_STDOUT="encrypted: .env -> .env.enc
gitz: added to this commit: .env.enc (it was not staged)
.env.enc
other.txt"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz encrypt by hand without git add of .env.enc: the next commit stages it itself"

( cd "${WORK}/a" && git push -q -u origin main 2> /dev/null ) || fail "git push failed"

# ---------- a clone, git pull ----------

git clone -q "${WORK}/remote.git" "${WORK}/b" 2> /dev/null || fail "git clone failed"

COMMAND='cd "${WORK}/b" && [[ ! -e .env ]] && gitz init | has "decrypted: .env.enc -> .env (GITZ_ENV)" && cmp -s .env "${WORK}/a/.env" && echo "the same .env as in a" && ls -l .env | cut -c 1-10'
EXPECTED_STDOUT="decrypted: .env.enc -> .env (GITZ_ENV)
the same .env as in a
-rw-------"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a clone: gitz init creates .env from .env.enc (readable only by the owner)"

sed -i.bak 's/token 4/token 5/' "${WORK}/a/.env" && rm "${WORK}/a/.env.bak"
( cd "${WORK}/a" && echo "t5" >> other.txt && git commit -q -a -m "token 5" 2> /dev/null && git push -q 2> /dev/null ) || fail "commit / push of token 5 failed"

COMMAND='cd "${WORK}/b" && git pull -q 2>&1; grep SECRET_TOKEN .env; gitz status | grep -A 1 "^GITZ_ENV" | tail -n 1'
EXPECTED_STDOUT="gitz: decrypted: .env.enc -> .env (GITZ_ENV)
SECRET_TOKEN=\"token 5\"
    .env -> .env.enc   in sync"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "git pull: .env.enc came changed, .env had no changes of its own: it is decrypted by the pull"

# ---------- changes of yours are never overwritten ----------

echo "LOCAL=mine" >> "${WORK}/b/.env"
( cd "${WORK}/a" && echo "z" >> other.txt && git commit -q -a -m "only other" 2> /dev/null && git push -q 2> /dev/null ) || fail "commit / push of other.txt failed"

COMMAND='cd "${WORK}/b" && git pull -q 2>&1; grep -c "LOCAL=mine" .env'
EXPECTED_STDOUT="1"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a pull which doesn't change .env.enc: nothing is said, the local change of .env waits for the next commit"

sed -i.bak 's/token 5/token 6/' "${WORK}/a/.env" && rm "${WORK}/a/.env.bak"
( cd "${WORK}/a" && echo "t6" >> other.txt && git commit -q -a -m "token 6" 2> /dev/null && git push -q 2> /dev/null ) || fail "commit / push of token 6 failed"

COMMAND='cd "${WORK}/b" && git pull -q 2>&1; grep -c "LOCAL=mine" .env; grep SECRET_TOKEN .env'
EXPECTED_STDOUT="gitz warning: GITZ_ENV: .env.enc changed, and .env has changes of yours which are in no commit: .env was NOT overwritten
  to keep yours (the next commit stores them):   gitz encrypt .env
  to take the version which came from git:       gitz decrypt .env
1
SECRET_TOKEN=\"token 5\""
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a pull which changes .env.enc while .env has a change of its own: .env is not touched, a warning gives both ways out"

COMMAND='cd "${WORK}/b" && gitz decrypt .env && grep SECRET_TOKEN .env; grep -c "LOCAL=mine" .env'
EXPECTED_STDOUT="decrypted: .env.enc -> .env
SECRET_TOKEN=\"token 6\"
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "the second way out of the warning: gitz decrypt takes the version from git (the local change is gone, as asked)"

# ---------- git checkout ----------

COMMAND='cd "${WORK}/a" && git checkout -q v1 2>&1; grep SECRET_TOKEN .env; git checkout -q main 2>&1; grep SECRET_TOKEN .env; git checkout -q v2 -- .env.enc 2>&1; grep SECRET_TOKEN .env'
EXPECTED_STDOUT="gitz: decrypted: .env.enc -> .env (GITZ_ENV)
SECRET_TOKEN=\"token 1\"
gitz: decrypted: .env.enc -> .env (GITZ_ENV)
SECRET_TOKEN=\"token 6\"
gitz: decrypted: .env.enc -> .env (GITZ_ENV)
SECRET_TOKEN=\"token 2\""
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "git checkout of an older commit and back, and a checkout of only the file .env.enc from an older commit: .env follows .env.enc every time"
