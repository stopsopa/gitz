#
# Test 017: GITZ_ENV in a team: clone, pull, merge, gitz status, gitz rekey.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/017/test.sh
#
# Ephemeral files (listed in tests/017/.gitignore): tmp/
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

# repository a: one file on GITZ_LIST (encrypted as a whole) and one file of GITZ_ENV (its values)
(
  cd "${WORK}/a" || exit 1
  gitz init > /dev/null || exit 1
  # the template came with an empty GITZ_ENV=( ): it is replaced
  sed -i.bak '/^GITZ_ENV=(/,/^)/d' gitz.sh && rm gitz.sh.bak
  cat <<'EEE' >> gitz.sh

GITZ_ENV=(
    ".env"
)
EEE
  cat <<'EEE' > .env
ENCODEMASK="/^SECRET_/"
SECRET_TOKEN="first token"
HOST=localhost
PORT=8080
MODE=production
SECRET_OTHER=other
## a note
EEE
  echo "whole file secret" > secret.txt
  gitz add secret.txt > /dev/null || exit 1
  git add gitz.sh secret.txt .env || exit 1
  git commit -q -m "secrets" 2> /dev/null || exit 1
  git push -q -u origin main 2> /dev/null || exit 1
) || fail "can't prepare repository a"

function shape {
  sed -E 's#securenv:[A-Za-z0-9+/=]+#securenv:<...>#g' "${@}"
}

# ---------- what is in git ----------

COMMAND='stored remote.git main:.env | shape; kind remote.git main:secret.txt'
EXPECTED_STDOUT='ENCODEMASK="/^SECRET_/"
SECRET_TOKEN="securenv:<...>"
HOST=localhost
PORT=8080
MODE=production
SECRET_OTHER="securenv:<...>"
## securenv:<...>
lines'
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "on the remote: .env itself, readable but for its values; the file of GITZ_LIST encrypted as a whole"

COMMAND='cd "${WORK}/a" && gitz status | grep -A 5 "^GITZ_ENV"; gitz status > /dev/null; echo "exit code of gitz status: ${?}"'
EXPECTED_STDOUT="GITZ_ENV: 1 file(s), stored in git with encrypted values (mask var: ENCODEMASK)
.env
    working directory        plain
    staged                   values encrypted
    last commit              values encrypted
    remote (origin/main)     values encrypted
exit code of gitz status: 0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz status: the file on four levels"

# ---------- a second clone ----------

git clone -q "${WORK}/remote.git" "${WORK}/b" 2> /dev/null || fail "git clone failed"

COMMAND='cd "${WORK}/b" && shape .env | grep SECRET_TOKEN; gitz status | grep -A 2 "^GITZ_ENV" | tail -n 1; gitz init | has "decrypted (the values): .env" "decrypted: secret.txt"; cmp -s .env "${WORK}/a/.env" && echo "the same .env as in a"; git status --short && echo "git: clean"'
EXPECTED_STDOUT="SECRET_TOKEN=\"securenv:<...>\"
    working directory        ENCRYPTED VALUES, not decrypted here  ->  gitz init
decrypted (the values): .env
decrypted: secret.txt
the same .env as in a
git: clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a clone: before gitz init the file is as it is stored, gitz init decrypts it in place (the same key: the same password), git sees nothing modified"

# ---------- an edit travels with plain git ----------

sed -i.bak 's/first token/second token/' "${WORK}/b/.env" && rm "${WORK}/b/.env.bak"

COMMAND='cd "${WORK}/b" && git status --short && git commit -q -a -m "second token" 2>&1 && git push -q 2> /dev/null && echo "pushed" && cd "${WORK}/a" && git pull -q 2>&1; grep SECRET_TOKEN .env; git status --short && echo "git: clean"'
EXPECTED_STDOUT=" M .env
gitz: committed with encrypted values: .env
pushed
gitz: decrypted: .env
SECRET_TOKEN=\"second token\"
git: clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "b edits .env, commit -a, push; a pulls: the new value is in its .env. Only git commands were used"

# ---------- merge: two clones change different values ----------
# (the two values are a few lines apart in the file: changes of neighbouring lines are a
# conflict for git in any file)

sed -i.bak 's/SECRET_OTHER=other/SECRET_OTHER=from-a/' "${WORK}/a/.env" && rm "${WORK}/a/.env.bak"
sed -i.bak 's/second token/third token/' "${WORK}/b/.env" && rm "${WORK}/b/.env.bak"
( cd "${WORK}/a" && git commit -q -a -m "other from a" 2> /dev/null && git push -q 2> /dev/null ) || fail "commit / push in a failed"

COMMAND='cd "${WORK}/b" && git commit -q -a -m "third token" 2> /dev/null && git pull -q --no-rebase --no-edit 2> /dev/null; grep "^SECRET_" .env; git status --short && echo "git: clean"; stored b HEAD:.env | grep -c "securenv:"'
EXPECTED_STDOUT="Auto-merging .env
SECRET_TOKEN=\"third token\"
SECRET_OTHER=from-a
git: clean
3"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a and b changed different values: git merges the stored files line by line, b has both changes, everything is stored encrypted"

( cd "${WORK}/b" && git push -q 2> /dev/null ) || fail "push of the merge failed"
( cd "${WORK}/a" && git pull -q 2> /dev/null ) || fail "pull in a failed"

# ---------- rekey ----------

key_load 2
cp "${WORK}/a/.env" "${WORK}/env.before"

COMMAND='cd "${WORK}/a" && OLD="$(git rev-parse :.env)" && gitz rekey "${KEY2}" | has "rekeyed, staged: secret.txt" "rekeyed, staged: .env" "the working directory was not touched"; git diff --cached --name-only; cmp -s .env "${WORK}/env.before" && echo "the plain .env was not touched"; [[ "$(git rev-parse :.env)" != "${OLD}" ]] && echo "the staged .env is another file"'
EXPECTED_STDOUT="rekeyed, staged: secret.txt
rekeyed, staged: .env
the working directory was not touched
.env
secret.txt
the plain .env was not touched
the staged .env is another file"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz rekey: the file of GITZ_LIST and the values of the file of GITZ_ENV are staged for the new key"

COMMAND='cd "${WORK}/a" && gitz rekey "${KEY2}"; export GITZ_SSH_KEY="${KEY2}"; git commit -q -m "gitz rekey" 2>&1; git push -q 2> /dev/null; git status --short && echo "git: clean"; gitz status > /dev/null; echo "exit code of gitz status: ${?}"'
EXPECTED_STDOUT="skipped: secret.txt (already for the new key)
skipped: .env (GITZ_ENV: already for the new key)
nothing to rekey
gitz: committed encrypted: secret.txt
gitz: committed with encrypted values: .env
git: clean
exit code of gitz status: 0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz rekey a second time: both skipped as already done. With the new key in GITZ_SSH_KEY: commit, push, git sees nothing modified"

# a new clone (not a pull into b: see tests/006, a pull with the new key can ask the filter about
# a working file whose stored version is still for the old key)
git clone -q "${WORK}/remote.git" "${WORK}/d" 2> /dev/null || fail "git clone of d failed"

COMMAND='cd "${WORK}/d" && gitz init 2>&1 | has "can'"'"'t be opened with this key" "decrypt failed for"; export GITZ_SSH_KEY="${KEY2}"; gitz init | has "decrypted (the values): .env"; cmp -s .env "${WORK}/a/.env" && echo "the same .env as in a"; cat secret.txt'
EXPECTED_STDOUT="can't be opened with this key
decrypted (the values): .env
the same .env as in a
whole file secret"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a new clone after the rekey: the old key opens nothing, the new key opens everything"

# ---------- gitz verify needs no key ----------

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY= SSH_AUTH_SOCK= gitz verify HEAD~2..HEAD'
EXPECTED_STDOUT="gitz verify: ok, 3 commit(s) checked, no listed file is stored plain (3 encrypted file version(s))"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz verify without any key: the stored values are recognized as encrypted by their content"
