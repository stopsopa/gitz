#
# Shared setup of all tests of gitz. Every check of a test goes through function "test" of the
# library bash/test.sh; this file only prepares the place where the commands run and gives a
# few helpers to use inside of COMMAND.
#
# Every tests/NNN/test.sh sources both, after defining _DIR (directory of the test), the
# library first:
#
#   source "${_DIR}/../../bash/test.sh" "${0}"
#   source "${_DIR}/../_lib.sh"
#
#   COMMAND='cd "${WORK}/a" && gitz status 2>&1 | has "3 file(s) listed"'
#   EXPECTED_STDOUT="3 file(s) listed"
#   EXPECTED_STDERR=""
#   EXPECTED_CODE="0"
#   test "status"
#
# All four (COMMAND, EXPECTED_STDOUT, EXPECTED_STDERR, EXPECTED_CODE) are required before every
# "test", they are unset after it. stdin of COMMAND is /dev/null.
# COMMAND is executed by eval in a subshell: variables and functions of the test are visible in
# it (so write it in single quotes and let it expand there), but "cd" or "export" made inside of
# it are gone after the test - do such things between the tests.
# "set -o pipefail" is on: exit code of "gitz ... | has ..." is the exit code of gitz.
#
# What the test gets:
#   _ROOT   root of the repository
#   BIN     the compiled gitz binary (compile.sh). Its directory is the first one in PATH: git
#           starts the filter and the hooks by the name "gitz"
#   WORK    ${_DIR}/tmp: everything the test produces is there, in the directory of the test
#           itself. It is NOT removed when the test ends (to look at what was left), the test
#           clears it at its beginning (this file does it). Ignored by git: tests/NNN/.gitignore
#   HOME    ${WORK}/home (empty: the git config and the keys of the developer can't influence the test)
#   pwd     ${WORK}
#   git     isolated: its global config is ${WORK}/gitconfig (identity for commits, branch "main")
#   KEY1, KEY2   ${WORK}/keys/key1.pub, key2.pub: two ssh keys without a passphrase
#   FP1, FP2     their fingerprints (SHA256:...), from ssh-keygen -lf
#   SSH_AUTH_SOCK   a private ssh-agent of the test (${WORK}/agent.sock), empty at the start.
#                   The agent of the developer is never asked and never changed
#   GITZ_SSH_KEY    ${KEY1}
#   GITZ_TEMPLATE   ${_ROOT}/gitz.template.sh (no network in the tests)
#   GITZ_CHECK_RESTART   false: gitz status doesn't look at the Keychain / startup files
#
# Helpers for COMMAND:
#   has <fragment> ...       filter: prints (one per line, in the order given) those fragments
#                            which are in stdin. For long outputs where only few things matter,
#                            also for "should not be there": give the fragment and don't expect it
#   stored <repo> <rev:path> content of a file as git has it (no filter): "stored a HEAD:.env",
#                            "stored remote.git main:.env", "stored a :.env" (the staged one)
#   kind <repo> <rev:path>   one word about that content: lines | blob (encrypted text / binary),
#                            plain, missing
#   keys_of <repo> <rev:path>   fingerprints of the keys which open that stored file
#   body <repo> <rev:path>   the stored file without its header (#ssenc1, #slot lines)
# Helpers for the setup between the tests:
#   key_load <1|2>, key_unload <1|2>     the key in / out of the private agent
#   new_remote                ${WORK}/remote.git: an empty bare repository, branch main
#   new_repo <name>           ${WORK}/<name>: a repository with one commit (README.md), origin = remote.git
#   fail <message>            ends the test script with an error
#
# WARNING: bash/test.sh defines function "test", so the builtin "test" is not available in the
# tests (use [[ ... ]]), and COMMAND, EXPECTED_*, RESULT_*, LABEL, STOP are its variables.
#

if [[ -z "${_DIR}" ]]; then
  echo "${BASH_SOURCE[0]} error: _DIR (directory of the test) has to be defined before this file is sourced"
  exit 1
fi

_ROOT="$(cd "${_DIR}/../.." && pwd)"

function fail {
  echo "${0} error: ${1}"
  exit 1
}

BIN="$(ls "${_ROOT}"/bin/*/gitz 2> /dev/null | head -n 1)"

if [[ ! -x "${BIN}" ]]; then
  fail "the gitz binary is not compiled (looked for >${_ROOT}/bin/*/gitz<), run: /bin/bash compile.sh"
fi

WORK="${_DIR}/tmp"

# cleaning procedure: everything the previous run left
rm -rf "${WORK}"
mkdir -p "${WORK}/home" "${WORK}/keys"
cd "${WORK}" || fail "can't cd to >${WORK}<"

REAL_HOME="${HOME}"
export HOME="${WORK}/home"

# git of the test knows nothing about the git config of the developer
export GIT_CONFIG_GLOBAL="${WORK}/gitconfig"
export GIT_CONFIG_NOSYSTEM="1"
cat <<EEE > "${GIT_CONFIG_GLOBAL}"
[user]
    name = gitz test
    email = gitz@test
[init]
    defaultBranch = main
[advice]
    detachedHead = false
EEE

# every variable of gitz comes from the test, nothing from the terminal it was started in
for NAME in $(env | grep -o '^GITZ_[A-Z_]*'); do
  unset "${NAME}"
done

export PATH="$(dirname "${BIN}"):${PATH}"
export GITZ_TEMPLATE="${_ROOT}/gitz.template.sh"
export NO_COLOR="1"
# "gitz status" would look into the Keychain of the developer (macOS) on every call: only the
# test which is about that line switches it on
export GITZ_CHECK_RESTART="false"

function gitz {
  "${BIN}" "${@}"
}

# ---------- two keys and a private ssh-agent ----------

# "< /dev/null": when the key file is already there (two runs of the same test at the same time,
# one removed tmp/ and the other one created the keys) ssh-keygen asks "Overwrite (y/n)?" and
# would wait for an answer forever: without stdin it fails, and the test says why
ssh-keygen -q -t ed25519 -N "" -C "gitz-test-key1" -f "${WORK}/keys/key1" < /dev/null || fail "ssh-keygen failed for >${WORK}/keys/key1< (is the same test running a second time right now?)"
ssh-keygen -q -t ed25519 -N "" -C "gitz-test-key2" -f "${WORK}/keys/key2" < /dev/null || fail "ssh-keygen failed for >${WORK}/keys/key2< (is the same test running a second time right now?)"

KEY1="${WORK}/keys/key1.pub"
KEY2="${WORK}/keys/key2.pub"
FP1="$(ssh-keygen -lf "${KEY1}" | cut -d " " -f 2)"
FP2="$(ssh-keygen -lf "${KEY2}" | cut -d " " -f 2)"

export GITZ_SSH_KEY="${KEY1}"

AGENT_SOCK="${WORK}/agent.sock"

# limit of the operating system for a path of a unix socket: 104 bytes on macOS, 108 on Linux
if [[ "${#AGENT_SOCK}" -gt 100 ]]; then
  fail "path of the socket >${AGENT_SOCK}< is too long (${#AGENT_SOCK}, limit is about 100): the repository is too deep in the filesystem"
fi

AGENT_OUT="$(ssh-agent -a "${AGENT_SOCK}")" || fail "ssh-agent could not be started on >${AGENT_SOCK}<"
AGENT_PID="$(echo "${AGENT_OUT}" | grep -o 'SSH_AGENT_PID=[0-9]*' | cut -d = -f 2)"

# from here every ssh-add, and gitz, talks to the private agent
export SSH_AUTH_SOCK="${AGENT_SOCK}"

# exit code 2: nobody answers on that socket. Without this check a key could end up in another agent
ssh-add -l > /dev/null 2>&1
if [[ "${?}" == "2" || -z "${AGENT_PID}" ]]; then
  fail "private ssh-agent doesn't answer on >${AGENT_SOCK}<"
fi

function agent_stop {
  if [[ -n "${AGENT_PID}" ]]; then
    # only an ssh-agent is killed, whatever happened to that pid meanwhile
    if [[ "$(ps -p "${AGENT_PID}" -o comm= 2> /dev/null)" == *ssh-agent* ]]; then
      kill "${AGENT_PID}" 2> /dev/null
    fi
    AGENT_PID=""
    rm -f "${AGENT_SOCK}"
  fi
}

function key_load {
  ssh-add -q "${WORK}/keys/key${1}" 2> /dev/null || fail "ssh-add of key${1} failed"
}

function key_unload {
  ssh-add -q -d "${WORK}/keys/key${1}.pub" 2> /dev/null
}

# ---------- helpers ----------

function has {
  local INPUT
  INPUT="$(cat)"
  local FRAGMENT
  for FRAGMENT in "${@}"; do
    if [[ "${INPUT}" == *"${FRAGMENT}"* ]]; then
      echo "${FRAGMENT}"
    fi
  done
}

function stored {
  git -C "${WORK}/${1}" cat-file blob "${2}"
}

function kind {
  local FIRST
  if ! git -C "${WORK}/${1}" cat-file -e "${2}" 2> /dev/null; then
    echo "missing"
    return 0
  fi
  FIRST="$(git -C "${WORK}/${1}" cat-file blob "${2}" | head -n 1)"
  case "${FIRST}" in
    "#ssenc1 lines "*) echo "lines" ;;
    "#ssenc1 blob "*) echo "blob" ;;
    *) echo "plain" ;;
  esac
}

function keys_of {
  git -C "${WORK}/${1}" cat-file blob "${2}" | grep '^#slot ssh ' | cut -d " " -f 4
}

function body {
  git -C "${WORK}/${1}" cat-file blob "${2}" | grep -v -E '^#(ssenc1|slot|seal) '
}

function new_remote {
  git init -q --bare -b main "${WORK}/remote.git" || fail "git init --bare failed"
}

function new_repo {
  git init -q -b main "${WORK}/${1}" || fail "git init failed"
  (
    cd "${WORK}/${1}" || exit 1
    git remote add origin "${WORK}/remote.git"
    echo "readme" > README.md
    git add README.md
    git commit -q -m "first commit"
  ) || fail "can't prepare repository >${WORK}/${1}<"
}

set -o pipefail

if [[ "$(type -t test_result)" != "function" ]]; then
  fail "the test library is not loaded: source \"\${_DIR}/../../bash/test.sh\" \"\${0}\" has to be in the test, in front of the line which sources _lib.sh"
fi

# the summary of bash/test.sh, and the private agent never stays behind (this replaces the EXIT
# trap which bash/test.sh set, and calls its test_result)
function gitz_test_exit {
  local CODE="${?}"
  agent_stop
  test_result "${CODE}"
}
trap gitz_test_exit EXIT
