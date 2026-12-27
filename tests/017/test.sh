#
# Test 017: GITZ_ENV in a team: a second clone, an edit through git, gitz status, gitz rekey.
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

# repository a: one file on GITZ_LIST (encrypted as a whole by git) and one pair of GITZ_ENV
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
SECRET_TOKEN="first token"
## a note
EEE
  echo "/.env" > .gitignore
  echo "whole file secret" > secret.txt
  gitz add secret.txt > /dev/null || exit 1
  gitz encrypt > /dev/null || exit 1
  git add gitz.sh .gitignore secret.txt .env.enc || exit 1
  git commit -q -m "secrets" 2> /dev/null || exit 1
  git push -q -u origin main 2> /dev/null || exit 1
) || fail "can't prepare repository a"

# ---------- what is in git ----------

COMMAND='git -C "${WORK}/a" ls-files | has ".env.enc" ".env"; stored remote.git main:.env.enc | sed -E "s#securenv:[A-Za-z0-9+/=]+#securenv:<...>#"; kind remote.git main:.env; kind remote.git main:secret.txt'
EXPECTED_STDOUT='.env.enc
.env
ENCODEMASK="/^SECRET_/"
HOST=localhost
SECRET_TOKEN="securenv:<...>"
## securenv:<...>
missing
lines'
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "on the remote: .env.enc as an ordinary readable file with encrypted values, no .env at all (the first has line only says that the name .env is inside of .env.enc)"

# ---------- gitz status ----------

COMMAND='cd "${WORK}/a" && gitz status | grep -A 1 "^GITZ_ENV"'
EXPECTED_STDOUT="GITZ_ENV: 1 pair(s), plain file -> file with encrypted values (gitz encrypt / gitz decrypt), mask var: ENCODEMASK
    .env -> .env.enc   in sync"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz status: the pair, and that both files say the same"

# ---------- a second clone ----------

git clone -q "${WORK}/remote.git" "${WORK}/b" 2> /dev/null || fail "git clone failed"
( cd "${WORK}/b" && gitz init > /dev/null ) || fail "gitz init failed in b"

COMMAND='cd "${WORK}/b" && ls -a | has ".env.enc" && [[ ! -e .env ]] && gitz status | grep -A 1 "^GITZ_ENV" | tail -n 1 && gitz decrypt && cmp -s .env "${WORK}/a/.env" && echo "the same .env as in a" && gitz status | grep -A 1 "^GITZ_ENV" | tail -n 1 && git status --short && echo "git: clean"'
EXPECTED_STDOUT=".env.enc
    .env -> .env.enc   .env is missing  ->  gitz decrypt
decrypted: .env.enc -> .env
the same .env as in a
    .env -> .env.enc   in sync
git: clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a clone: only .env.enc came, status says what to run, gitz decrypt gives the .env of the first clone (the same key: the same password)"

# ---------- an edit travels through git ----------

sed -i.bak 's/first token/second token/' "${WORK}/b/.env" && rm "${WORK}/b/.env.bak"

COMMAND='cd "${WORK}/b" && gitz status | grep -A 1 "^GITZ_ENV" | tail -n 1; gitz status > /dev/null; echo "exit code of gitz status: ${?}"; gitz encrypt && git status --short && git commit -q -a -m "second token" 2> /dev/null && git push -q 2> /dev/null && echo "pushed"'
EXPECTED_STDOUT="    .env -> .env.enc   DIFFERENT  ->  gitz encrypt (your plain file is newer) or gitz decrypt (the encrypted one is)
exit code of gitz status: 0
encrypted: .env -> .env.enc
 M .env.enc
pushed"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "b edits .env: status says DIFFERENT (not an error), gitz encrypt, an ordinary commit and push of .env.enc"

COMMAND='cd "${WORK}/a" && git pull -q 2> /dev/null && grep -c "first token" .env && gitz status | grep -A 1 "^GITZ_ENV" | tail -n 1 && gitz decrypt && grep SECRET_TOKEN .env'
EXPECTED_STDOUT="1
    .env -> .env.enc   DIFFERENT  ->  gitz encrypt (your plain file is newer) or gitz decrypt (the encrypted one is)
decrypted: .env.enc -> .env
SECRET_TOKEN=\"second token\""
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a pulls: nothing is decrypted by itself, status says DIFFERENT, gitz decrypt brings the new value"

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY= gitz status | grep -A 1 "^GITZ_ENV" | tail -n 1'
EXPECTED_STDOUT="    .env -> .env.enc   not compared (the key is needed)"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "gitz status without the key: the pair is listed, not compared"

# ---------- rekey ----------

key_load 2
cp "${WORK}/a/.env" "${WORK}/env.before"
cp "${WORK}/a/.env.enc" "${WORK}/enc.before"

COMMAND='cd "${WORK}/a" && gitz rekey "${KEY2}" | has "rekeyed, staged: secret.txt" "rekeyed, staged: .env.enc (GITZ_ENV)" "only the encrypted files of GITZ_ENV were written again" "the working directory was not touched"; git diff --cached --name-only; cmp -s .env "${WORK}/env.before" && echo "the plain .env was not touched"; cmp -s .env.enc "${WORK}/enc.before" || echo ".env.enc is another file"'
EXPECTED_STDOUT="rekeyed, staged: secret.txt
rekeyed, staged: .env.enc (GITZ_ENV)
only the encrypted files of GITZ_ENV were written again
.env.enc
secret.txt
the plain .env was not touched
.env.enc is another file"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz rekey: the file of GITZ_LIST and the encrypted file of GITZ_ENV are both for the new key, and staged"

COMMAND='cd "${WORK}/a" && gitz decrypt 2>&1 | has "decrypt failed for" "another key"; cmp -s .env "${WORK}/env.before" && echo "the plain .env is still there"; export GITZ_SSH_KEY="${KEY2}"; gitz decrypt && gitz encrypt && gitz status | grep -A 1 "^GITZ_ENV" | tail -n 1'
EXPECTED_STDOUT="decrypt failed for
another key
the plain .env is still there
not changed: .env.enc -> .env
not changed: .env -> .env.enc
    .env -> .env.enc   in sync"
EXPECTED_STDERR=""
# 1: gitz status, the rekey is not committed yet (the last commit is still for the old key)
EXPECTED_CODE="1"
test "after the rekey: the old key can't decrypt (and destroys nothing), the new key gives exactly the same .env"

# the rekey run again with the old key still in GITZ_SSH_KEY: nothing left to do
COMMAND='cd "${WORK}/a" && gitz rekey "${KEY2}"'
EXPECTED_STDOUT="skipped: secret.txt (already for the new key)
skipped: .env.enc (GITZ_ENV: already for the new key)
nothing to rekey"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz rekey a second time: both are skipped as already done"

( cd "${WORK}/a" && GITZ_SSH_KEY="${KEY2}" git commit -q -m "gitz rekey" 2> /dev/null && GITZ_SSH_KEY="${KEY2}" git push -q 2> /dev/null ) || fail "commit / push after the rekey failed"

# A new clone, not a pull into b: b has secret.txt (GITZ_LIST) in its working directory, and a
# pull with the new key can ask the filter to compare it with the version stored for the old
# key, which the new key can't open (depends on timestamps: it failed on Linux, not on macOS).
# That is about gitz rekey and GITZ_LIST (tests/006), not about GITZ_ENV
git clone -q "${WORK}/remote.git" "${WORK}/d" 2> /dev/null || fail "git clone of d failed"

COMMAND='cd "${WORK}/d" && export GITZ_SSH_KEY="${KEY2}" && gitz init > /dev/null && gitz decrypt && cmp -s .env "${WORK}/a/.env" && echo "the same .env as in a" && cat secret.txt'
EXPECTED_STDOUT="decrypted: .env.enc -> .env
the same .env as in a
whole file secret"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a new clone after the rekey: with the new key everything opens, .env is the one of a"

# ---------- a repository with GITZ_ENV only ----------

new_repo c
(
  cd "${WORK}/c" || exit 1
  gitz init > /dev/null || exit 1
  sed -i.bak '/^GITZ_ENV=(/,/^)/d' gitz.sh && rm gitz.sh.bak
  printf '\nGITZ_ENV=(\n    "app.env::app.env.enc"\n    "never.env::never.env.enc"\n)\nGITZ_MASK=MASK\n' >> gitz.sh
  printf 'MASK=^S\nS=1\n' > app.env
  gitz encrypt app.env > /dev/null || exit 1
) || fail "can't prepare repository c"

COMMAND='cd "${WORK}/c" && gitz rekey "${KEY2}" | has "rekeyed: app.env.enc (GITZ_ENV; git doesn'"'"'t track it: nothing staged)" "skipped: never.env.enc (GITZ_ENV: the file doesn'"'"'t exist)"; GITZ_SSH_KEY="${KEY2}" gitz status | grep -A 2 "^GITZ_ENV"'
EXPECTED_STDOUT="rekeyed: app.env.enc (GITZ_ENV; git doesn't track it: nothing staged)
skipped: never.env.enc (GITZ_ENV: the file doesn't exist)
GITZ_ENV: 2 pair(s), plain file -> file with encrypted values (gitz encrypt / gitz decrypt), mask var: MASK
    app.env -> app.env.enc   in sync
    never.env -> never.env.enc   both files are missing"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "nothing on GITZ_LIST, only pairs: gitz rekey works on them alone (a file git doesn't track is written, not staged)"
