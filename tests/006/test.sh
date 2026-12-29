#
# Test 006: rekey: every listed file for another key, checked with gitz status and ssh-keygen.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/006/test.sh
#
# Ephemeral files (listed in tests/006/.gitignore): tmp/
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

# Not new_remote: this remote is not bare, so after the test its files are there in
# tmp/remote.git to look at, as they are stored (encrypted: no gitz filter in that repository).
# "updateInstead": a push into the checked out branch updates those files too
git init -q -b main "${WORK}/remote.git" || fail "git init of the remote failed"
git -C "${WORK}/remote.git" config receive.denyCurrentBranch updateInstead
new_repo a

(
  cd "${WORK}/a"
  printf 'A=1\nB=2\nC=3\n' > .env
  mkdir -p secrets
  head -c 500 /dev/urandom > secrets/cert.bin
  gitz init > /dev/null
  gitz add .env secrets/cert.bin > /dev/null || exit 1
  # GITZ_ENV: only the values of the names which match the mask are encrypted
  # (the template came with an empty GITZ_ENV=( ): it is replaced)
  sed -i.bak '/^GITZ_ENV=(/,/^)/d' gitz.sh && rm gitz.sh.bak
  printf '\nGITZ_ENV=(\n    "app.env"\n)\n' >> gitz.sh
  printf 'ENCODEMASK="/^SECRET_/"\nSECRET_TOKEN="first token"\nHOST=localhost\nPORT=8080\nSECRET_OTHER=other\n' > app.env
  git add gitz.sh .env secrets/cert.bin app.env
  git commit -q -m "secrets" 2> /dev/null
  git push -q -u origin main 2> /dev/null
) || fail "setup of repository a failed"

cp "${WORK}/a/secrets/cert.bin" "${WORK}/cert.bin.original"
body a HEAD:.env > "${WORK}/env.body.key1"
cp "${WORK}/a/app.env" "${WORK}/app.env.original"
stored a HEAD:app.env > "${WORK}/app.env.key1"
STAGED_ENV="$(git -C "${WORK}/a" rev-parse :.env)"

# ---------- before: key1 everywhere ----------

# the fingerprint is taken from the key file, like a person would do it
COMMAND='cd "${WORK}/a" && gitz status | grep "encrypted \[" | sed "s/.*encrypted \[//; s/\]$//" | sort -u; ssh-keygen -lf "${KEY1}" | cut -d " " -f 2; eval "$(gitz status | tail -n 1)"'
EXPECTED_STDOUT="${FP1}
${FP1}
${FP1}"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "before: status shows one key for every stored version, it is the fingerprint of key1"

# ---------- rekey needs both keys in the agent ----------

COMMAND='cd "${WORK}/a" && gitz rekey "${KEY2}" 2>&1 | has "the key of <new key> (${FP2}) has to be loaded in the ssh-agent" "ssh-add \"${WORK}/keys/key2\""; [[ "$(git rev-parse :.env)" == "${STAGED_ENV}" ]] && echo "nothing changed"'
EXPECTED_STDOUT="the key of <new key> (${FP2}) has to be loaded in the ssh-agent
ssh-add \"${WORK}/keys/key2\"
nothing changed"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "rekey with the new key not in the agent: fails, nothing changed"

COMMAND='cd "${WORK}/a" && gitz rekey 2>&1 | head -n 1; gitz rekey "${KEY1}" 2>&1'
EXPECTED_STDOUT="gitz error: usage: gitz rekey <new key> [--rewrap-only]
gitz error: the new key is the key of GITZ_SSH_KEY (${FP1}): nothing to do"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "rekey: no argument, the same key"

# ---------- the rekey ----------

key_load 2

COMMAND='cd "${WORK}/a" && gitz rekey "${KEY2}" | has "rekeyed, staged: .env" "rekeyed, staged: secrets/cert.bin" "rekeyed, staged: app.env" "old key: ${FP1}" "new key: ${FP2}" "export GITZ_SSH_KEY=\"${KEY2}\"" "git commit -m \"gitz rekey\""'
EXPECTED_STDOUT="rekeyed, staged: .env
rekeyed, staged: secrets/cert.bin
rekeyed, staged: app.env
old key: ${FP1}
new key: ${FP2}
export GITZ_SSH_KEY=\"${KEY2}\"
git commit -m \"gitz rekey\""
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "rekey: the listed files are staged for the new key, and it says what to do next"

COMMAND='keys_of a :.env; keys_of a :secrets/cert.bin; keys_of a HEAD:.env; kind a :.env; kind a :secrets/cert.bin; cat "${WORK}/a/.env"; cmp "${WORK}/a/secrets/cert.bin" "${WORK}/cert.bin.original" && echo "working directory untouched"'
EXPECTED_STDOUT="${FP2}
${FP2}
${FP1}
lines
blob
A=1
B=2
C=3
working directory untouched"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "staged: key2. Last commit: still key1. Working directory: untouched"

# GITZ_SSH_KEY still names the old key
COMMAND='cd "${WORK}/a" && git status --short 2>&1 | has "the stored version can'"'"'t be opened with this key: it is encrypted for [${FP2}], GITZ_SSH_KEY is ${FP1}" "(after \"gitz rekey\": GITZ_SSH_KEY has to name the new key)"'
EXPECTED_STDOUT="the stored version can't be opened with this key: it is encrypted for [${FP2}], GITZ_SSH_KEY is ${FP1}
(after \"gitz rekey\": GITZ_SSH_KEY has to name the new key)"
EXPECTED_STDERR=""
EXPECTED_CODE="128"
test "git with the old GITZ_SSH_KEY: stopped, with the reason"

export GITZ_SSH_KEY="${KEY2}"

COMMAND='cd "${WORK}/a" && git status --short && git commit -q -m "gitz rekey" 2>&1 && git push -q 2>&1 && git status --short && echo "clean"'
EXPECTED_STDOUT="M  .env
M  app.env
M  secrets/cert.bin
gitz: committed encrypted: .env, secrets/cert.bin
gitz: committed with encrypted values: app.env
gitz: pushed encrypted: .env, secrets/cert.bin
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "GITZ_SSH_KEY changed to key2: commit, push, clean"

# ---------- after: key2 everywhere, compared like before ----------

COMMAND='cd "${WORK}/a" && gitz status | grep "encrypted \[" | sed "s/.*encrypted \[//; s/\]$//" | sort -u; ssh-keygen -lf "${KEY2}" | cut -d " " -f 2; eval "$(gitz status | tail -n 1)"; keys_of remote.git main:.env; keys_of remote.git main:secrets/cert.bin'
EXPECTED_STDOUT="${FP2}
${FP2}
${FP2}
${FP2}
${FP2}"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "after: status shows key2 for every stored version (also on the remote), it is the fingerprint of key2"

# a new data key: no stored line is the same as before
COMMAND='body remote.git main:.env > "${WORK}/env.body.key2"; wc -l < "${WORK}/env.body.key2" | tr -d " "; comm -12 <(sort "${WORK}/env.body.key1") <(sort "${WORK}/env.body.key2") | wc -l | tr -d " "'
EXPECTED_STDOUT="3
0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "rekey gives a new data key: every stored line changed"

# GITZ_ENV: on the remote only the values of SECRET_ names are encrypted, each one anew
COMMAND='stored remote.git main:app.env > "${WORK}/app.env.key2"; sed -E "s#securenv:[A-Za-z0-9+/=]+#securenv:<...>#g" "${WORK}/app.env.key2"; diff <(grep -v securenv: "${WORK}/app.env.key1") <(grep -v securenv: "${WORK}/app.env.key2") && echo "other lines identical"; comm -12 <(grep securenv: "${WORK}/app.env.key1" | sort) <(grep securenv: "${WORK}/app.env.key2" | sort) | wc -l | tr -d " "; cmp "${WORK}/a/app.env" "${WORK}/app.env.original" && echo "working directory untouched"'
EXPECTED_STDOUT='ENCODEMASK="/^SECRET_/"
SECRET_TOKEN="securenv:<...>"
HOST=localhost
PORT=8080
SECRET_OTHER="securenv:<...>"
other lines identical
0
working directory untouched'
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "GITZ_ENV after rekey: every encrypted value changed, the other lines did not"

# ---------- who can read what ----------

git clone -q "${WORK}/remote.git" "${WORK}/b" || fail "git clone failed"

COMMAND='cd "${WORK}/b" && GITZ_SSH_KEY="${KEY1}" gitz init | has "can'"'"'t be opened with this key: it is encrypted for [${FP2}], GITZ_SSH_KEY is ${FP1}"; echo "exit code of gitz init: ${PIPESTATUS[0]}"; head -n 1 .env | cut -d " " -f 1,2'
EXPECTED_STDOUT="can't be opened with this key: it is encrypted for [${FP2}], GITZ_SSH_KEY is ${FP1}
exit code of gitz init: 1
#ssenc1 lines"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a clone with the old key: the files can't be decrypted, they stay encrypted"

COMMAND='cd "${WORK}/b" && gitz init | has "decrypted: .env, secrets/cert.bin" "decrypted (the values): app.env"; cmp app.env "${WORK}/app.env.original" && echo "app.env identical"; cat .env; cmp secrets/cert.bin "${WORK}/cert.bin.original" && echo "binary identical"; git status --short && echo "clean"'
EXPECTED_STDOUT="decrypted: .env, secrets/cert.bin
decrypted (the values): app.env
app.env identical
A=1
B=2
C=3
binary identical
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a clone with the new key: decrypted"

# what a rekey does not do: the old commits are still there, for the old key
COMMAND='cd "${WORK}/a" && git cat-file blob HEAD~1:.env | GITZ_SSH_KEY="${KEY1}" gitz smudge .env'
EXPECTED_STDOUT="A=1
B=2
C=3"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the commit before the rekey still opens with the old key (change the secrets after a leak)"

# ---------- --rewrap-only: back to key1, only the key lines change ----------

COMMAND='cd "${WORK}/a" && gitz rekey "${KEY1}" --rewrap-only | has "rekeyed, staged: .env" "--rewrap-only: only the key lines changed"; keys_of a :.env; diff <(body a HEAD:.env) <(body a :.env) && echo "body identical"; diff <(stored a HEAD:.env | grep "^#slot") <(stored a :.env | grep "^#slot") > /dev/null || echo "key line changed"'
EXPECTED_STDOUT="rekeyed, staged: .env
--rewrap-only: only the key lines changed
${FP1}
body identical
key line changed"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "rekey --rewrap-only: the body of the stored file stays byte for byte, the key line changes"

export GITZ_SSH_KEY="${KEY1}"

COMMAND='cd "${WORK}/a" && git commit -q -m "rewrap to key1" 2>&1 && git status --short && cat .env && gitz status | grep "not the key" | cut -c1-24; git push -q 2>&1; gitz status > /dev/null && echo "status ok"'
EXPECTED_STDOUT="gitz: committed encrypted: .env, secrets/cert.bin
gitz: committed with encrypted values: app.env
A=1
B=2
C=3
    remote (origin/main)
    remote (origin/main)
gitz: pushed encrypted: .env, secrets/cert.bin
status ok"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "committed with key1 again: status complains until the remote has it too, then everything is consistent"
