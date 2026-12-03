#
# Test 003: a second clone: encrypted until gitz init, then pull and push in both directions.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/003/test.sh
#
# Ephemeral files (listed in tests/003/.gitignore): tmp/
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
  printf 'A=1\nB=2\n' > .env
  mkdir -p secrets
  head -c 70000 /dev/urandom > secrets/cert.bin
  gitz init > /dev/null
  gitz add .env secrets/cert.bin > /dev/null && git add gitz.sh .env secrets/cert.bin
  git commit -q -m "secrets" 2> /dev/null
  git push -q -u origin main 2> /dev/null
) || fail "setup of repository a failed"

git clone -q "${WORK}/remote.git" "${WORK}/b" || fail "git clone failed"

# ---------- the clone before "gitz init" ----------

COMMAND='cd "${WORK}/b" && head -n 1 .env | cut -d " " -f 1,2 && head -n 1 secrets/cert.bin | cut -d " " -f 1,2 && grep -c "A=1" .env'
EXPECTED_STDOUT="#ssenc1 lines
#ssenc1 blob
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "a fresh clone has the listed files encrypted in the working directory"

COMMAND='cd "${WORK}/b" && gitz status | has "ok   gitz.sh: 2 file(s) listed" "FAIL filters: not set up in this clone" "FAIL hooks: missing" "working directory        ENCRYPTED, not decrypted here  ->  gitz init"'
EXPECTED_STDOUT="ok   gitz.sh: 2 file(s) listed
FAIL filters: not set up in this clone
FAIL hooks: missing
working directory        ENCRYPTED, not decrypted here  ->  gitz init"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "status in the fresh clone says: gitz init"

# ---------- gitz init in the clone ----------

key_unload 1

COMMAND='cd "${WORK}/b" && gitz init | has "hooks installed" "the listed files stay encrypted in the working directory" "then run again: gitz init" "gitz is ready"; echo "exit code of gitz init: ${PIPESTATUS[0]}"; head -n 1 .env | cut -d " " -f 1,2'
EXPECTED_STDOUT="hooks installed
the listed files stay encrypted in the working directory
then run again: gitz init
exit code of gitz init: 1
#ssenc1 lines"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "init without the key in the agent: set up, but the files stay encrypted, exit code 1"

key_load 1

COMMAND='cd "${WORK}/b" && gitz init && cat .env && cmp secrets/cert.bin "${WORK}/a/secrets/cert.bin" && echo "binary identical" && git status --short && echo "clean"'
EXPECTED_STDOUT="everything is already in place
decrypted: .env, secrets/cert.bin
gitz is ready in this repository.
A=1
B=2
binary identical
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "init with the key: the listed files are decrypted, git status is clean"

# ---------- a -> remote -> b ----------

(
  cd "${WORK}/a"
  printf 'A=1\nB=2\nC=from-a\n' > .env
  printf 'new-secret\n' > secrets/new.txt
  gitz add secrets/new.txt > /dev/null && git add gitz.sh secrets/new.txt
  git commit -q -am "from a" 2> /dev/null
  git push -q 2> /dev/null
) || fail "push from a failed"

COMMAND='cd "${WORK}/b" && git pull -q 2>&1 && cat .env secrets/new.txt && git status --short && echo "clean"'
EXPECTED_STDOUT="gitz: decrypted: .env, secrets/new.txt
A=1
B=2
C=from-a
new-secret
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "pull in b: says what was decrypted, the files are plain"

# ---------- b -> remote -> a ----------

COMMAND='cd "${WORK}/b" && printf "A=1\nB=2\nC=from-a\nD=from-b\n" > .env && git commit -q -am "from b" 2>&1 && git push -q 2>&1; kind remote.git main:.env; kind remote.git main:secrets/new.txt; kind remote.git main:secrets/cert.bin; stored remote.git main:.env | grep -c "from-b"'
EXPECTED_STDOUT="gitz: committed encrypted: .env
gitz: pushed encrypted: .env, secrets/cert.bin, secrets/new.txt
lines
lines
blob
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "commit and push from b: the remote has everything encrypted"

COMMAND='cd "${WORK}/a" && git pull -q 2>&1 && cat .env && git status --short && echo "clean"'
EXPECTED_STDOUT="gitz: decrypted: .env
A=1
B=2
C=from-a
D=from-b
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "pull in a: the change of b arrives plain"

# the three sides store the same blob
COMMAND='[[ "$(git -C "${WORK}/a" rev-parse HEAD:.env)" == "$(git -C "${WORK}/remote.git" rev-parse main:.env)" && "$(git -C "${WORK}/b" rev-parse HEAD:.env)" == "$(git -C "${WORK}/remote.git" rev-parse main:.env)" ]] && echo "a = remote = b"'
EXPECTED_STDOUT="a = remote = b"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a, the remote and b store the same encrypted blob"

# ---------- pull without the key ----------

(
  cd "${WORK}/a"
  printf 'A=1\nB=2\nC=from-a\nD=from-b\nE=again-a\n' > .env
  git commit -q -am "again a" 2> /dev/null
  git push -q 2> /dev/null
) || fail "second push from a failed"

key_unload 1

COMMAND='cd "${WORK}/b" && git pull 2>&1 | has "has to be loaded in the ssh-agent" "ssh-add \"${WORK}/keys/key1\""; grep -c "again-a" .env'
EXPECTED_STDOUT="has to be loaded in the ssh-agent
ssh-add \"${WORK}/keys/key1\"
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "pull without the key in the agent: stopped in the filter, with the ssh-add to run"

key_load 1

# git stopped in the middle of updating the working directory: one command brings it back
COMMAND='cd "${WORK}/b" && git reset -q --hard origin/main 2>&1; cat .env | tail -n 1; git status --short && echo "clean"'
EXPECTED_STDOUT="E=again-a
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "with the key back: git reset --hard origin/main finishes the pull"
