#
# Test 016: GITZ_ENV: env files stored in git with encrypted values, through the filter of git.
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

# the template came with an empty GITZ_ENV=( ): it is replaced with two files
sed -i.bak '/^GITZ_ENV=(/,/^)/d' "${WORK}/a/gitz.sh" && rm "${WORK}/a/gitz.sh.bak"

cat <<'EEE' >> "${WORK}/a/gitz.sh"

GITZ_ENV=(
    ".env"
    # a comment between the files
    "conf/prod env.env"   # a space in the path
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

# ---------- git add encrypts the values, the working file stays plain ----------

COMMAND='cd "${WORK}/a" && git add gitz.sh .env "conf/prod env.env" && git commit -q -m "env files" 2>&1; cmp -s .env "${WORK}/env.original" && echo "the working file was not touched"; git status --short && echo "git: clean"'
EXPECTED_STDOUT="gitz: committed with encrypted values: .env, conf/prod env.env
the working file was not touched
git: clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "git add + git commit of the files of GITZ_ENV: nothing else to run, the working file stays plain"

COMMAND='stored a HEAD:.env | shape && echo "---" && stored a "HEAD:conf/prod env.env" | shape'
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
test "what git stores: only values matched by the mask and ## comments are encrypted (a value of 3 lines is one line), the rest is as it was"

COMMAND='{ stored a HEAD:.env; stored a "HEAD:conf/prod env.env"; } | has "quoted" "inline comment" "tok en" "value" "hidden" "BEGIN" "line two" "prod-password" "localhost"'
EXPECTED_STDOUT="localhost"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "nothing of the secrets is readable in what git stores (quotes and inline comments are encrypted with the value)"

# ---------- deterministic: git sees an unchanged file as unchanged ----------

COMMAND='cd "${WORK}/a" && BEFORE="$(git rev-parse :.env)" && touch .env && git add .env && git status --short && [[ "$(git rev-parse :.env)" == "${BEFORE}" ]] && echo "staged again: the very same stored file"'
EXPECTED_STDOUT="staged again: the very same stored file"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the same file encrypted again gives the same bytes: git has nothing to commit"

# ---------- one edited value = one changed stored line, git diff shows plain text ----------

sed -i.bak 's/^export SECRET_API_TOKEN=.*/export SECRET_API_TOKEN="another"/' "${WORK}/a/.env" && rm "${WORK}/a/.env.bak"
echo "SECRET_NEW=new" >> "${WORK}/a/.env"

COMMAND='cd "${WORK}/a" && git diff -- .env | grep "^[+-][^+-]"; git commit -q -a -m "edit" 2>&1; git diff --no-textconv HEAD~1 HEAD -- .env | grep "^[+-][^+-]" | shape; git diff HEAD~1 HEAD -- .env | grep "^[+-][^+-]"'
EXPECTED_STDOUT='-export SECRET_API_TOKEN="tok en"
+export SECRET_API_TOKEN="another"
+SECRET_NEW=new
gitz: committed with encrypted values: .env
-export SECRET_API_TOKEN="securenv:<...>"
+export SECRET_API_TOKEN="securenv:<...>"
+SECRET_NEW="securenv:<...>"
-export SECRET_API_TOKEN="tok en"
+export SECRET_API_TOKEN="another"
+SECRET_NEW=new'
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "one edited value and one new variable: git diff shows plain text, the stored file changes in exactly these lines"

# ---------- checkout decrypts ----------

COMMAND='cd "${WORK}/a" && rm .env && git checkout -q -- .env 2>&1; grep -c "SECRET_NEW=new" .env; git checkout -q HEAD~1 2>&1; cmp -s .env "${WORK}/env.original" && echo "the older commit: exactly the original file (quotes, inline comment, 3 lines of PEM)"; git checkout -q main 2>&1; grep SECRET_API_TOKEN .env'
EXPECTED_STDOUT="1
gitz: decrypted: .env
the older commit: exactly the original file (quotes, inline comment, 3 lines of PEM)
gitz: decrypted: .env
export SECRET_API_TOKEN=\"another\""
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "git checkout writes the plain file: a removed file, an older commit (byte for byte the original), and back"

# ---------- the mask ----------

printf 'SECRET_PROD=prod-password\n' > "${WORK}/a/conf/prod env.env"

COMMAND='cd "${WORK}/a" && git add "conf/prod env.env" 2>&1 | has "mask var '"'"'ENCODEMASK'"'"' not found in the file or in the environment" "ENCODEMASK=\"/^SECRET_/\""; echo "exit code of git add: ${PIPESTATUS[0]}"; stored a ":conf/prod env.env" | has "prod-password"'
EXPECTED_STDOUT="mask var 'ENCODEMASK' not found in the file or in the environment
ENCODEMASK=\"/^SECRET_/\"
exit code of git add: 128"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "no mask variable in the file: git add is refused with the line to add, nothing plain is staged"

COMMAND='cd "${WORK}/a" && printf "ENCODEMASK=.\nSECRET_PROD=x\n" > "conf/prod env.env"; git add "conf/prod env.env" 2>&1 | has "the mask of var '"'"'ENCODEMASK'"'"' matches '"'"'ENCODEMASK'"'"' itself"; printf "ENCODEMASK=(\nA=1\n" > "conf/prod env.env"; git add "conf/prod env.env" 2>&1 | has "invalid regex in mask var '"'"'ENCODEMASK'"'"'"; printf "ENCODEMASK=^A\nA=\"never closed\n" > "conf/prod env.env"; git add "conf/prod env.env" 2>&1 | has "unterminated \" quoted value for var '"'"'A'"'"' starting at line 2"'
EXPECTED_STDOUT="the mask of var 'ENCODEMASK' matches 'ENCODEMASK' itself
invalid regex in mask var 'ENCODEMASK'
unterminated \" quoted value for var 'A' starting at line 2"
EXPECTED_STDERR=""
EXPECTED_CODE="128"
test "a mask which would encrypt itself, a mask which is not a regular expression, a quote which is never closed: git add is refused"

( cd "${WORK}/a" && git checkout -q HEAD -- "conf/prod env.env" ) || fail "can't restore conf/prod env.env"

# GITZ_MASK: another name for the variable which holds the mask. In a repository of its own:
# the mask variable is one for all files of GITZ_ENV of a repository
new_repo m
(
  cd "${WORK}/m" || exit 1
  gitz init > /dev/null || exit 1
  sed -i.bak '/^GITZ_ENV=(/,/^)/d' gitz.sh && rm gitz.sh.bak
  printf '\nGITZ_ENV=(\n    "app.env"\n)\nGITZ_MASK="MY_MASK"   # instead of ENCODEMASK\n' >> gitz.sh
  printf 'ENCODEMASK=^SECRET\nMY_MASK=^PUBLIC\nSECRET_PROD=prod-password\nPUBLIC_URL=https://example.com\n' > app.env
) || fail "can't prepare repository m"

COMMAND='cd "${WORK}/m" && git add gitz.sh app.env && stored m :app.env | shape; printf "ENCODEMASK=^SECRET\nSECRET_PROD=x\n" > app.env; git add app.env 2>&1 | has "mask var '"'"'MY_MASK'"'"' not found"'
EXPECTED_STDOUT="ENCODEMASK=^SECRET
MY_MASK=^PUBLIC
SECRET_PROD=prod-password
PUBLIC_URL=\"securenv:<...>\"
mask var 'MY_MASK' not found"
EXPECTED_STDERR=""
EXPECTED_CODE="128"
test "GITZ_MASK in gitz.sh: the mask is taken from that variable, ENCODEMASK is an ordinary variable then; a file without that variable is refused"

# ---------- the key ----------

key_unload 1
echo "SECRET_LATER=later" >> "${WORK}/a/.env"

COMMAND='cd "${WORK}/a" && git add .env 2>&1 | has "key ${FP1} is not loaded in ssh-agent" "has to be loaded in the ssh-agent" "ssh-add \"${WORK}/keys/key1\""; echo "exit code of git add: ${PIPESTATUS[0]}"; GITZ_SSH_KEY= git add .env 2>&1 | has "env var GITZ_SSH_KEY is not defined"'
EXPECTED_STDOUT="key ${FP1} is not loaded in ssh-agent
has to be loaded in the ssh-agent
ssh-add \"${WORK}/keys/key1\"
exit code of git add: 128
env var GITZ_SSH_KEY is not defined"
EXPECTED_STDERR=""
EXPECTED_CODE="128"
test "the key is not in the ssh-agent, or GITZ_SSH_KEY is not defined: git add of a file of GITZ_ENV is refused"

key_load 1

# the three ways to name the key give the same password: the same stored file
COMMAND='cd "${WORK}/a" && git add .env && FIRST="$(git rev-parse :.env)" && for VALUE in "${WORK}/keys/key1" "${KEY1}" "${FP1}"; do touch .env; GITZ_SSH_KEY="${VALUE}" git add .env; [[ "$(git rev-parse :.env)" == "${FIRST}" ]] && echo "the same stored file"; done'
EXPECTED_STDOUT="the same stored file
the same stored file
the same stored file"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "private key file, public key file, fingerprint: the same key, the same password, the same stored file"

( cd "${WORK}/a" && git commit -q -m "later" 2> /dev/null ) || fail "commit failed"

# ---------- another key ----------

key_load 2

COMMAND='cd "${WORK}/a" && rm .env && GITZ_SSH_KEY="${KEY2}" git checkout -q -- .env 2>&1 | has ">.env<: decrypt failed for" "another key"; git checkout -q -- .env && grep -c "SECRET_LATER=later" .env'
EXPECTED_STDOUT=">.env<: decrypt failed for
another key
1"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "another key can't decrypt: the checkout fails and says why; the right key writes the file"

key_unload 2

# ---------- the guards read what is really stored ----------

# staged around the filter (plumbing): the plain file as it is
COMMAND='cd "${WORK}/a" && echo "y" > other.txt && git add other.txt && git update-index --cacheinfo "100644,$(git hash-object -w --no-filters .env),.env" && git commit -q -m "plain" 2>&1 | has "gitz pre-commit: this commit: >.env< is in GITZ_ENV of gitz.sh but these values are stored PLAIN: SECRET_KEY, SECRET_API_TOKEN, SECRET_SPACED, ## comment, PEM, SECRET_NEW, SECRET_LATER" "git add --renormalize" "gitz pre-commit: the commit is stopped"; gitz status | grep -A 3 "^\.env$"; echo "exit code of gitz status: ${PIPESTATUS[0]}"'
EXPECTED_STDOUT="gitz pre-commit: this commit: >.env< is in GITZ_ENV of gitz.sh but these values are stored PLAIN: SECRET_KEY, SECRET_API_TOKEN, SECRET_SPACED, ## comment, PEM, SECRET_NEW, SECRET_LATER
git add --renormalize
gitz pre-commit: the commit is stopped
.env
    working directory        plain
    staged                   PLAIN: SECRET_KEY, SECRET_API_TOKEN, SECRET_SPACED, ## comment, PEM, SECRET_NEW, SECRET_LATER
    last commit              values encrypted
exit code of gitz status: 1"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a file of GITZ_ENV staged plain around the filter: pre-commit stops the commit and names the values, gitz status shows it and fails"

COMMAND='cd "${WORK}/a" && git add --renormalize -- .env && git commit -q -m "other" 2>&1; gitz status | grep -A 3 "^GITZ_ENV"; gitz verify HEAD~3..HEAD'
EXPECTED_STDOUT="GITZ_ENV: 2 file(s), stored in git with encrypted values (mask var: ENCODEMASK)
.env
    working directory        plain
    staged                   values encrypted
gitz verify: ok, 3 commit(s) checked, no listed file is stored plain (0 encrypted file version(s))"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the fix from the message works; gitz status lists the files, gitz verify (no key needed) finds nothing"

# ---------- a broken GITZ_ENV is a broken gitz.sh ----------

cp "${WORK}/a/gitz.sh" "${WORK}/gitz.sh.saved"
sed -i.bak 's/^    "\.env"$/    ".env::.env.enc"/' "${WORK}/a/gitz.sh" && rm "${WORK}/a/gitz.sh.bak"

# (git add of a NEW file below: git gives a file to the filter only when it has to read it, and
# a file which did not change since it was staged is often not read at all, depending on timestamps)
COMMAND='cd "${WORK}/a" && gitz status 2>&1 | has "FAIL gitz.sh: line" "pairs \"plain file::encrypted file\" are gone: list the file itself"; echo "new" > probe.txt; git add probe.txt 2>&1 | has "are gone: list the file itself"'
EXPECTED_STDOUT="FAIL gitz.sh: line
pairs \"plain file::encrypted file\" are gone: list the file itself
are gone: list the file itself"
EXPECTED_STDERR=""
EXPECTED_CODE="128"
test "a pair of the first version of GITZ_ENV: gitz.sh is broken, the message says what to write instead, and git is stopped like with a broken GITZ_LIST"

cp "${WORK}/gitz.sh.saved" "${WORK}/a/gitz.sh"

COMMAND='cd "${WORK}/a" && gitz add .env 2>&1 | has "is on GITZ_LIST and in GITZ_ENV of gitz.sh: a file is encrypted either as a whole (GITZ_LIST) or by its values (GITZ_ENV)" "nothing was added"; grep -c "\"\.env\"" gitz.sh'
EXPECTED_STDOUT="is on GITZ_LIST and in GITZ_ENV of gitz.sh: a file is encrypted either as a whole (GITZ_LIST) or by its values (GITZ_ENV)
nothing was added
1"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a file of GITZ_ENV can't be put on GITZ_LIST too: gitz add refuses and puts gitz.sh back"
