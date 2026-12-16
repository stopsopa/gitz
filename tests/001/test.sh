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

# the test library (function "test"), then the shared setup of the tests of this project
source "${_DIR}/../../bash/test.sh" "${0}"
source "${_DIR}/../_lib.sh"

COMMAND='gitz --version'
EXPECTED_STDOUT="gitz dev"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--version"

COMMAND='gitz --help | has "gitz init" "gitz add <file or directory>..." "gitz remove <file>..." "gitz status" "gitz verify" "gitz rekey <new key>" "gitz --update" "GITZ_SSH_KEY:" "SSH_AUTH_SOCK:" "GITZ_EVENT_ADD:" "    default       : >" "    shell         : >" "    used by gitz  : >" "---|" "defined in this shell  "'
EXPECTED_STDOUT="gitz init
gitz add <file or directory>...
gitz remove <file>...
gitz status
gitz verify
gitz rekey <new key>
gitz --update
GITZ_SSH_KEY:
SSH_AUTH_SOCK:
GITZ_EVENT_ADD:
    default       : >
    shell         : >
    used by gitz  : >"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--help: commands, and one block for each env var (no table)"

# the block of one variable: its description, then default / shell / used by gitz
# (the line length: with no variable defined, a value from the shell may be as long as it wants)
# (from /: the help shows also .git/.env of the current repository, and this repository can have one)
COMMAND='cd / && GITZ_CONFIRM=false gitz --help | grep -A 4 "^GITZ_CONFIRM:"; GITZ_CONFIRM= gitz --help | grep -A 4 "^GITZ_CONFIRM:" | tail -n 3; GITZ_SSH_KEY= GITZ_TEMPLATE= SSH_AUTH_SOCK= GITZ_CHECK_RESTART= gitz --help | awk "length > 100" | wc -l | tr -d " "'
EXPECTED_STDOUT="GITZ_CONFIRM:
  false: gitz --update doesn't ask before replacing the binary
    default       : >true<
    shell         : >false<
    used by gitz  : >false<
    default       : >true<
    shell         : ><
    used by gitz  : >true<
0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--help: a variable defined in the shell, the same one not defined; no line of the help is longer than 100 characters"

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

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY="${WORK}/keys/nothing.pub" gitz add .env 2>&1 | has "is not a key file which can be read" "it has to be the path of a private key file, of a public key file (*.pub), or a fingerprint (SHA256:...)"'
EXPECTED_STDOUT="is not a key file which can be read
it has to be the path of a private key file, of a public key file (*.pub), or a fingerprint (SHA256:...)"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "GITZ_SSH_KEY which is not a file"

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY="${WORK}/gitconfig" gitz add .env 2>&1 | has "it has to be a key file made by ssh-keygen: the private one or the public one, *.pub"'
EXPECTED_STDOUT="it has to be a key file made by ssh-keygen: the private one or the public one, *.pub"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "GITZ_SSH_KEY which is a file, but not a key"

# the key is defined, but not loaded in the agent
COMMAND='cd "${WORK}/a" && gitz add .env 2>&1 | has "has to be loaded in the ssh-agent" "ssh-add \"${WORK}/keys/key1\""'
EXPECTED_STDOUT="has to be loaded in the ssh-agent
ssh-add \"${WORK}/keys/key1\""
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "add fails when the key is not loaded in the ssh-agent, and says which ssh-add to run"

# ---------- the three ways to name the key: private key file, public key file, fingerprint ----------

# a private key without a .pub file next to it, and one protected with a passphrase:
# only the part of the file which is not encrypted is read, the passphrase is never needed
cp "${WORK}/keys/key1" "${WORK}/keys/alone"
ssh-keygen -q -t ed25519 -N "a passphrase" -C "gitz-test-locked" -f "${WORK}/keys/locked" || fail "ssh-keygen failed"
FP_LOCKED="$(ssh-keygen -lf "${WORK}/keys/locked.pub" | cut -d " " -f 2)"
rm "${WORK}/keys/locked.pub"

COMMAND='cd "${WORK}/a" && for VALUE in "${WORK}/keys/key1" "${WORK}/keys/key1.pub" "${WORK}/keys/alone" "${FP1}"; do GITZ_SSH_KEY="${VALUE}" gitz status | grep "^ok   GITZ_SSH_KEY" | sed "s/.*(\(SHA256:.*\))/\1/"; done; echo "expected: ${FP1}"'
EXPECTED_STDOUT="${FP1}
${FP1}
${FP1}
${FP1}
expected: ${FP1}"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "private key file, public key file, private key file without .pub, fingerprint: the same key"

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY="${WORK}/keys/locked" gitz status | has "(${FP_LOCKED})" "ssh-add \"${WORK}/keys/locked\""'
EXPECTED_STDOUT="(${FP_LOCKED})
ssh-add \"${WORK}/keys/locked\""
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "a private key with a passphrase: its fingerprint is read without the passphrase (it is not in the agent: status fails)"

# the private key file only names the key: the agent signs
key_load 1

COMMAND='cd "${WORK}/a" && GITZ_SSH_KEY="${WORK}/keys/alone" gitz add .env | has "added to gitz.sh: .env" && GITZ_SSH_KEY="${WORK}/keys/alone" git add gitz.sh .env && [[ "$(keys_of a :.env)" == "${FP1}" ]] && echo "encrypted for key1" && GITZ_SSH_KEY="${WORK}/keys/alone" gitz status | tail -n 1 && eval "$(GITZ_SSH_KEY="${WORK}/keys/alone" gitz status | tail -n 1)"'
EXPECTED_STDOUT="added to gitz.sh: .env
encrypted for key1
    ssh-keygen -lf \"${WORK}/keys/alone\" | cut -d \" \" -f 2
${FP1}"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "GITZ_SSH_KEY = path of the private key: git add encrypts with that key, status prints the ssh-keygen line for that file"

key_unload 1

COMMAND='cd "${WORK}/a" && echo "more" >> .env && GITZ_SSH_KEY="${WORK}/keys/alone" git add .env 2>&1 | has "has to be loaded in the ssh-agent" "ssh-add \"${WORK}/keys/alone\""'
EXPECTED_STDOUT="has to be loaded in the ssh-agent
ssh-add \"${WORK}/keys/alone\""
EXPECTED_STDERR=""
EXPECTED_CODE="128"
test "the private key file is never used to sign: without the key in the agent git is stopped"
