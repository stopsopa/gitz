#
# Test 016: GITZ_ENV: gitz encrypt and gitz decrypt, env files with encrypted values.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/016/test.sh
#
# Ephemeral files (listed in tests/016/.gitignore): tmp/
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
( cd "${WORK}/a" && gitz init > /dev/null ) || fail "gitz init failed"

# base64 of every encrypted value replaced with <...>: what is left has to be exactly the same in every run
function shape {
  sed -E 's#securenv:[A-Za-z0-9+/=]+#securenv:<...>#g' "${@}"
}

# ---------- GITZ_ENV of gitz.sh is empty (as it comes from the template) ----------

COMMAND='cd "${WORK}/a" && gitz encrypt'
EXPECTED_STDOUT=""
EXPECTED_STDERR='gitz error: nothing is listed in GITZ_ENV of gitz.sh: add the pairs "plain file::encrypted file" there, e.g.
    GITZ_ENV=(
        ".env::.env.enc"
    )'
EXPECTED_CODE="1"
test "gitz encrypt with an empty GITZ_ENV in gitz.sh: says what to write there"

# ---------- two pairs ----------

# the template came with an empty GITZ_ENV=( ): it is replaced with the two pairs
sed -i.bak '/^GITZ_ENV=(/,/^)/d' "${WORK}/a/gitz.sh" && rm "${WORK}/a/gitz.sh.bak"

cat <<'EEE' >> "${WORK}/a/gitz.sh"

GITZ_ENV=(
    ".env::.env.enc"
    # a comment between the pairs
    "conf/prod env.env::conf/enc/prod env.env.enc"   # a space in the path, a directory which is not there yet
)
EEE

mkdir -p "${WORK}/a/conf"

cat <<'EEE' > "${WORK}/a/.env"
# Database configuration
ENCODEMASK="/^(SECRET_|PEM<dollar>)/"
DB_HOST="localhost"
DB_PORT=5432
SECRET_KEY='single $quoted' # inline comment
export SECRET_API_TOKEN="tok en"
  SECRET_SPACED = value
## a hidden comment
##
PEM="-----BEGIN PRIVATE KEY-----
line two
-----END PRIVATE KEY-----"
PEM_NOT=readable
APP_ENV=development
EEE

cat <<'EEE' > "${WORK}/a/conf/prod env.env"
ENCODEMASK=^SECRET
SECRET_PROD=prod-password
PUBLIC_URL=https://example.com
EEE

cp "${WORK}/a/.env" "${WORK}/env.original"

COMMAND='cd "${WORK}/a" && gitz encrypt'
EXPECTED_STDOUT="encrypted: .env -> .env.enc
encrypted: conf/prod env.env -> conf/enc/prod env.env.enc"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz encrypt: every pair, plain file -> encrypted file (its directory is created)"

COMMAND='cd "${WORK}/a" && shape .env.enc && echo "---" && shape "conf/enc/prod env.env.enc"'
EXPECTED_STDOUT='# Database configuration
ENCODEMASK="/^(SECRET_|PEM<dollar>)/"
DB_HOST="localhost"
DB_PORT=5432
SECRET_KEY="securenv:<...>"
export SECRET_API_TOKEN="securenv:<...>"
  SECRET_SPACED ="securenv:<...>"
## securenv:<...>
##
PEM="securenv:<...>"
PEM_NOT=readable
APP_ENV=development
---
ENCODEMASK=^SECRET
SECRET_PROD="securenv:<...>"
PUBLIC_URL=https://example.com'
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the encrypted file: only values matched by the mask and ## comments are encrypted (a value of 3 lines is one line), the rest is as it was"

COMMAND='cd "${WORK}/a" && cat .env.enc "conf/enc/prod env.env.enc" | has "quoted" "inline comment" "tok en" "value" "hidden" "BEGIN" "line two" "prod-password" "localhost"; cmp -s .env "${WORK}/env.original" && echo "the plain file was not touched"'
EXPECTED_STDOUT="localhost
the plain file was not touched"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "nothing of the secrets is readable in the encrypted files (quotes and inline comments are encrypted with the value)"

cp "${WORK}/a/.env.enc" "${WORK}/enc.first"

COMMAND='cd "${WORK}/a" && gitz encrypt && cmp -s .env.enc "${WORK}/enc.first" && echo "byte for byte the same"'
EXPECTED_STDOUT="not changed: .env -> .env.enc
not changed: conf/prod env.env -> conf/enc/prod env.env.enc
byte for byte the same"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "deterministic: encrypting again gives the same file, and says that nothing changed"

# ---------- decrypt ----------

rm "${WORK}/a/.env" "${WORK}/a/conf/prod env.env"

COMMAND='cd "${WORK}/a" && gitz decrypt && cmp -s .env "${WORK}/env.original" && echo "exactly the original" && cat "conf/prod env.env" && ls -l .env | cut -c 1-10'
EXPECTED_STDOUT="decrypted: .env.enc -> .env
decrypted: conf/enc/prod env.env.enc -> conf/prod env.env
exactly the original
ENCODEMASK=^SECRET
SECRET_PROD=prod-password
PUBLIC_URL=https://example.com
-rw-------"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz decrypt: the plain files come back byte for byte (quotes, inline comment, 3 lines of PEM), readable only by the owner"

COMMAND='cd "${WORK}/a" && gitz decrypt'
EXPECTED_STDOUT="not changed: .env.enc -> .env
not changed: conf/enc/prod env.env.enc -> conf/prod env.env"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz decrypt again: nothing changed"

# ---------- one edited value = one changed line ----------

sed -i.bak 's/^export SECRET_API_TOKEN=.*/export SECRET_API_TOKEN="another"/' "${WORK}/a/.env" && rm "${WORK}/a/.env.bak"
echo "SECRET_NEW=new" >> "${WORK}/a/.env"

COMMAND='cd "${WORK}/a" && gitz encrypt .env && diff "${WORK}/enc.first" .env.enc | grep -c "^[<>]" ; diff "${WORK}/enc.first" .env.enc | grep "^[<>]" | shape'
EXPECTED_STDOUT='encrypted: .env -> .env.enc
3
< export SECRET_API_TOKEN="securenv:<...>"
> export SECRET_API_TOKEN="securenv:<...>"
> SECRET_NEW="securenv:<...>"'
EXPECTED_STDERR=""
# 1: the exit code of diff, the files are different
EXPECTED_CODE="1"
test "one edited value and one new variable: only these lines of the encrypted file change (a clean git diff)"

# ---------- files given as arguments ----------

echo "SECRET_MORE=x" >> "${WORK}/a/conf/prod env.env"
echo "SECRET_MORE=y" >> "${WORK}/a/.env"

COMMAND='cd "${WORK}/a/conf" && gitz encrypt "prod env.env" && cd enc && gitz decrypt "prod env.env.enc" && cd "${WORK}/a" && gitz encrypt "conf/enc/prod env.env.enc" && grep -c "SECRET_MORE" .env.enc'
EXPECTED_STDOUT="encrypted: conf/prod env.env -> conf/enc/prod env.env.enc
not changed: conf/enc/prod env.env.enc -> conf/prod env.env
not changed: conf/prod env.env -> conf/enc/prod env.env.enc
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "a file as argument (relative to the current directory, the plain or the encrypted one): only its pair, the other pair is not touched"

COMMAND='cd "${WORK}/a" && gitz encrypt .env "conf/prod env.env" .env.enc'
EXPECTED_STDOUT="encrypted: .env -> .env.enc
not changed: conf/prod env.env -> conf/enc/prod env.env.enc"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "several files, the same pair named twice: every pair once"

COMMAND='cd "${WORK}/a" && gitz encrypt README.md; gitz decrypt --force'
EXPECTED_STDOUT=""
EXPECTED_STDERR="gitz error: >README.md< is not in a pair of GITZ_ENV of gitz.sh
gitz error: usage: gitz decrypt [<file>...]   (no file: every pair of GITZ_ENV of gitz.sh)"
EXPECTED_CODE="1"
test "a file which is in no pair; an option"

# ---------- all or nothing ----------

cp "${WORK}/a/.env.enc" "${WORK}/enc.second"
echo "SECRET_LATER=z" >> "${WORK}/a/.env"
mv "${WORK}/a/conf/prod env.env" "${WORK}/prod.saved"

COMMAND='cd "${WORK}/a" && gitz encrypt; cmp -s .env.enc "${WORK}/enc.second" && echo "nothing was written"'
EXPECTED_STDOUT="nothing was written"
EXPECTED_STDERR="gitz error: >conf/prod env.env< doesn't exist, there is nothing to encrypt (GITZ_ENV: conf/prod env.env <-> conf/enc/prod env.env.enc; the other direction: gitz decrypt)"
EXPECTED_CODE="0"
test "a plain file which doesn't exist: an error, and the other pair is not written either"

mv "${WORK}/prod.saved" "${WORK}/a/conf/prod env.env"

# ---------- the mask ----------

cat <<'EEE' > "${WORK}/a/conf/prod env.env"
SECRET_PROD=prod-password
EEE

COMMAND='cd "${WORK}/a" && gitz encrypt "conf/prod env.env" 2>&1 | has "mask var '"'"'ENCODEMASK'"'"' not found in the file or in the environment" "ENCODEMASK=\"/^SECRET_/\""; ENCODEMASK="PROD<dollar>" gitz encrypt "conf/prod env.env" && shape "conf/enc/prod env.env.enc"'
EXPECTED_STDOUT="mask var 'ENCODEMASK' not found in the file or in the environment
ENCODEMASK=\"/^SECRET_/\"
encrypted: conf/prod env.env -> conf/enc/prod env.env.enc
SECRET_PROD=\"securenv:<...>\""
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "no mask variable in the file: an error which shows the line to add; the mask of the environment is used when the file has none"

cat <<'EEE' > "${WORK}/a/conf/prod env.env"
ENCODEMASK=.
SECRET_PROD=prod-password
EEE

COMMAND='cd "${WORK}/a" && gitz encrypt "conf/prod env.env" 2>&1 | has "the mask of var '"'"'ENCODEMASK'"'"' matches '"'"'ENCODEMASK'"'"' itself"; printf "ENCODEMASK=(\nA=1\n" > "conf/prod env.env"; gitz encrypt "conf/prod env.env" 2>&1 | has "invalid regex in mask var '"'"'ENCODEMASK'"'"'"; printf "ENCODEMASK=^A\nA=\"never closed\n" > "conf/prod env.env"; gitz encrypt "conf/prod env.env" 2>&1 | has "unterminated \" quoted value for var '"'"'A'"'"' starting at line 2"'
EXPECTED_STDOUT="the mask of var 'ENCODEMASK' matches 'ENCODEMASK' itself
invalid regex in mask var 'ENCODEMASK'
unterminated \" quoted value for var 'A' starting at line 2"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "a mask which would encrypt itself, a mask which is not a regular expression, a quote which is never closed: errors, nothing is written"

# GITZ_MASK: another name for the variable which holds the mask
cat <<'EEE' >> "${WORK}/a/gitz.sh"
GITZ_MASK="MY_MASK"   # instead of ENCODEMASK
EEE

cat <<'EEE' > "${WORK}/a/conf/prod env.env"
ENCODEMASK=^SECRET
MY_MASK=^PUBLIC
SECRET_PROD=prod-password
PUBLIC_URL=https://example.com
EEE

COMMAND='cd "${WORK}/a" && gitz encrypt "conf/prod env.env" && shape "conf/enc/prod env.env.enc" && rm "conf/prod env.env" && gitz decrypt "conf/prod env.env" && grep PUBLIC_URL "conf/prod env.env"; gitz encrypt .env 2>&1 | has "mask var '"'"'MY_MASK'"'"' not found"'
EXPECTED_STDOUT="encrypted: conf/prod env.env -> conf/enc/prod env.env.enc
ENCODEMASK=^SECRET
MY_MASK=^PUBLIC
SECRET_PROD=prod-password
PUBLIC_URL=\"securenv:<...>\"
decrypted: conf/enc/prod env.env.enc -> conf/prod env.env
PUBLIC_URL=https://example.com
mask var 'MY_MASK' not found"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "GITZ_MASK in gitz.sh: the mask is taken from that variable, ENCODEMASK is an ordinary variable then"

sed -i.bak '/^GITZ_MASK=/d' "${WORK}/a/gitz.sh" && rm "${WORK}/a/gitz.sh.bak"

# ---------- the key ----------

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY= gitz encrypt 2>&1 | has "gitz error: env var GITZ_SSH_KEY is not defined"; GITZ_SSH_KEY= gitz decrypt 2>&1 | has "gitz error: env var GITZ_SSH_KEY is not defined"'
EXPECTED_STDOUT="gitz error: env var GITZ_SSH_KEY is not defined
gitz error: env var GITZ_SSH_KEY is not defined"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "encrypt and decrypt need GITZ_SSH_KEY"

key_unload 1
cp "${WORK}/a/.env.enc" "${WORK}/enc.third"

COMMAND='cd "${WORK}/a" && gitz encrypt 2>&1 | has "key ${FP1} is not loaded in ssh-agent" "has to be loaded in the ssh-agent" "ssh-add \"${WORK}/keys/key1\""; gitz decrypt 2>&1 | has "ssh-add \"${WORK}/keys/key1\""; cmp -s .env.enc "${WORK}/enc.third" && echo "nothing was written"'
EXPECTED_STDOUT="key ${FP1} is not loaded in ssh-agent
has to be loaded in the ssh-agent
ssh-add \"${WORK}/keys/key1\"
ssh-add \"${WORK}/keys/key1\"
nothing was written"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the key is not in the ssh-agent: both stop and say which ssh-add to run"

key_load 1

# the three ways to name the key give the same password: the same encrypted file
COMMAND='cd "${WORK}/a" && gitz encrypt .env > /dev/null && cp .env.enc "${WORK}/enc.fourth" && for VALUE in "${WORK}/keys/key1" "${KEY1}" "${FP1}"; do GITZ_SSH_KEY="${VALUE}" gitz encrypt .env; done'
EXPECTED_STDOUT="not changed: .env -> .env.enc
not changed: .env -> .env.enc
not changed: .env -> .env.enc"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "private key file, public key file, fingerprint: the same key, the same password, the same encrypted file"

# ---------- another key ----------

key_load 2

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY="${KEY2}" gitz decrypt .env 2>&1 | has "gitz error: >.env.enc<: decrypt failed for" "another key" "GITZ_SSH_KEY is ${FP2}"; GITZ_SSH_KEY="${KEY2}" gitz encrypt .env && cmp -s .env.enc "${WORK}/enc.fourth" || echo "another encrypted file"; gitz encrypt .env && cmp -s .env.enc "${WORK}/enc.fourth" && echo "back to the first one"'
EXPECTED_STDOUT="gitz error: >.env.enc<: decrypt failed for
another key
GITZ_SSH_KEY is ${FP2}
encrypted: .env -> .env.enc
another encrypted file
encrypted: .env -> .env.enc
back to the first one"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "another key: it can't decrypt, and it encrypts to another file; the first key gives the first file again"

key_unload 2

# ---------- a broken GITZ_ENV is a broken gitz.sh ----------

# (git add of a NEW file below: git gives a file to the filter only when it has to read it, and
# a file which did not change since it was staged is often not read at all, depending on timestamps)
cp "${WORK}/a/gitz.sh" "${WORK}/gitz.sh.saved"
sed -i.bak 's/"\.env::\.env\.enc"/".env"/' "${WORK}/a/gitz.sh" && rm "${WORK}/a/gitz.sh.bak"

COMMAND='cd "${WORK}/a" && gitz encrypt 2>&1 | has "gitz error: gitz.sh: line" "GITZ_ENV: >.env< is not a pair: \"plain file::encrypted file\", e.g. \".env::.env.enc\""; gitz status 2>&1 | has "FAIL gitz.sh: line"; echo "new" > probe.txt; git add probe.txt 2>&1 | has "is not a pair"'
EXPECTED_STDOUT="gitz error: gitz.sh: line
GITZ_ENV: >.env< is not a pair: \"plain file::encrypted file\", e.g. \".env::.env.enc\"
FAIL gitz.sh: line
is not a pair"
EXPECTED_STDERR=""
EXPECTED_CODE="128"
test "an element which is not a pair: gitz.sh is broken, said by every command, and git is stopped like with a broken GITZ_LIST"

cp "${WORK}/gitz.sh.saved" "${WORK}/a/gitz.sh"

# ---------- the plain file in git ----------

COMMAND='cd "${WORK}/a" && git add .env && gitz encrypt .env; git rm -q --cached .env && gitz encrypt .env'
EXPECTED_STDOUT="not changed: .env -> .env.enc
warning: .env is tracked by git PLAIN, with its secrets: only .env.enc is meant to be committed
  take it out of git and ignore it: git rm --cached \".env\" && echo \"/.env\" >> .gitignore
not changed: .env -> .env.enc"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the plain file staged in git: a warning with the way out; no warning when git doesn't track it"

# a plain file which is also on GITZ_LIST is stored encrypted as a whole: no warning
COMMAND='cd "${WORK}/a" && gitz add .env > /dev/null && git add gitz.sh .env && kind a :.env && gitz encrypt .env && gitz decrypt .env'
EXPECTED_STDOUT="lines
not changed: .env -> .env.enc
not changed: .env.enc -> .env"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the plain file on GITZ_LIST too (git stores it encrypted as a whole): both work together, no warning"
