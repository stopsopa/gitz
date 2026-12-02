#
# Test 001: what gitz says about itself, and which commands need GITZ_SSH_KEY.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/001/test.sh
#
# Ephemeral files (listed in tests/001/.gitignore): tmp/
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

source "${_DIR}/../_lib.sh"

COMMAND='gitz --version'
EXPECTED_STDOUT="gitz dev"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--version"

COMMAND='gitz --help | has "gitz init" "gitz add <file or directory>..." "gitz remove <file>..." "gitz status" "gitz verify" "gitz rekey <new key>" "gitz --update" "variable" "defined in this shell" "used by gitz" "GITZ_SSH_KEY" "SSH_AUTH_SOCK"'
EXPECTED_STDOUT="gitz init
gitz add <file or directory>...
gitz remove <file>...
gitz status
gitz verify
gitz rekey <new key>
gitz --update
variable
defined in this shell
used by gitz
GITZ_SSH_KEY
SSH_AUTH_SOCK"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--help: commands and the table of env vars"

# the table: default | defined in this shell | used by gitz
COMMAND='GITZ_CONFIRM=false gitz --help | grep "^  GITZ_CONFIRM .*|" | tr -s " "'
EXPECTED_STDOUT=" GITZ_CONFIRM | true | false | false"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--help: a defined variable is shown next to its default"

COMMAND='gitz | has "gitz init"'
EXPECTED_STDOUT="gitz init"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "no arguments: the help, exit code 1"

COMMAND='gitz nonsense'
EXPECTED_STDOUT=""
EXPECTED_STDERR="gitz error: unknown command >nonsense<, see: gitz --help"
EXPECTED_CODE="1"
test "unknown command"

mkdir -p "${WORK}/nogit"

COMMAND='cd "${WORK}/nogit" && GIT_CEILING_DIRECTORIES="${WORK}" gitz status'
EXPECTED_STDOUT=""
EXPECTED_STDERR="gitz error: not inside the working directory of a git repository"
EXPECTED_CODE="1"
test "outside of a git repository"

# ---------- GITZ_SSH_KEY not defined: only init, verify, --help, --version work ----------

new_remote
new_repo a
echo "A=1" > "${WORK}/a/.env"

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY= gitz init 2>&1 | has "created gitz.sh" "gitz is ready in this repository." "env var GITZ_SSH_KEY is not defined"'
EXPECTED_STDOUT="created gitz.sh
gitz is ready in this repository.
env var GITZ_SSH_KEY is not defined"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "init works without GITZ_SSH_KEY (and says that it is missing)"

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY= gitz add .env 2>&1 | has "gitz error: env var GITZ_SSH_KEY is not defined"; cat gitz.sh | grep -c "\.env"'
EXPECTED_STDOUT="gitz error: env var GITZ_SSH_KEY is not defined
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "add fails without GITZ_SSH_KEY, the list is not changed"

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY= gitz rekey "${KEY2}" 2>&1 | has "gitz error: env var GITZ_SSH_KEY is not defined"'
EXPECTED_STDOUT="gitz error: env var GITZ_SSH_KEY is not defined"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "rekey fails without GITZ_SSH_KEY"

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY= gitz status 2>&1 | has "FAIL env var GITZ_SSH_KEY is not defined"'
EXPECTED_STDOUT="FAIL env var GITZ_SSH_KEY is not defined"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "status fails without GITZ_SSH_KEY"

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY= gitz verify'
EXPECTED_STDOUT="gitz verify: ok, 1 commit(s) checked, no listed file is stored plain (0 encrypted file version(s))"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "verify needs no key"

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY="${WORK}/keys/nothing.pub" gitz add .env 2>&1 | has "is neither a fingerprint (SHA256:...) nor a public key file which can be read"'
EXPECTED_STDOUT="is neither a fingerprint (SHA256:...) nor a public key file which can be read"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "GITZ_SSH_KEY which is not a file"

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY="${WORK}/keys/key1" gitz add .env 2>&1 | has "it has to be the PUBLIC key file, *.pub"'
EXPECTED_STDOUT="it has to be the PUBLIC key file, *.pub"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "GITZ_SSH_KEY which is the private key"

# the key is defined, but not loaded in the agent
COMMAND='cd "${WORK}/a" && gitz add .env 2>&1 | has "has to be loaded in the ssh-agent" "ssh-add \"${WORK}/keys/key1\""'
EXPECTED_STDOUT="has to be loaded in the ssh-agent
ssh-add \"${WORK}/keys/key1\""
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "add fails when the key is not loaded in the ssh-agent, and says which ssh-add to run"
