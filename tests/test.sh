#
# Main runner of all tests of gitz: the unit tests (cargo test), then tests/NNN/test.sh one by one.
# Exits with 0 if all pass, stops with non zero exit code on the first failing test.
#
# usage (pwd doesn't matter), after compiling:
#
#   /bin/bash compile.sh
#   /bin/bash tests/test.sh
#
# To run just one test call it directly:
#
#   /bin/bash tests/003/test.sh
#
# Every test works in its own tests/NNN/tmp (left there to look at, removed at the beginning of
# the next run), with its own git config, its own home directory and a private ssh-agent: the
# git config, the keys and the ssh-agent of the developer are never used and never changed.
#
# Needs: git, ssh-keygen, ssh-agent, ssh-add, cargo (cargo test, and tests/009 compiles gitz
# three times: it is the slow one).
#
# When a new test is added in tests/ add it to the list below too.
#
# 001   --help, --version, which commands need GITZ_SSH_KEY
# 002   init, add, commit, push: plain here, encrypted in git and on the remote; one edited
#       line = one changed stored line; status
# 003   a second clone: encrypted until gitz init, pull and push in both directions
# 004   guards of the filter: key not in the agent, GITZ_SSH_KEY not defined, broken gitz.sh,
#       a line deleted from the list, a renamed file; gitz remove
# 005   guards which read what is stored: pre-commit, pre-push, gitz verify, a clone without
#       gitz init, the report after a pull
# 006   rekey, checked with gitz status and ssh-keygen; --rewrap-only
# 007   git diff, git log -p, merges and conflicts of encrypted files
# 008   gitz init in detail: existing hooks, another filter, gitz not in PATH, the template,
#       add without init, special characters in file names
# 009   gitz --update against releases in a local directory (slow)
# 010   example/auto.sh: the whole guide of the example as one script
# 011   GITZ_EVENT_ADD: a command of the user run after gitz add (frame, paths on stdin, exit code)
# 012   shell/GITZ_EVENT_ADD.sh: the example command, which writes added paths to ignore files
# 013   the env file .git/.env of a repository wins over the shell; gitz --env
# 014   the env file .env (when there is no .git/.env; not when git tracks it)
# 015   symbolic links in gitz add: skipped, and said
# 016   GITZ_ENV: gitz encrypt / gitz decrypt, env files with encrypted values; the mask,
#       GITZ_MASK, files as arguments, the key, a broken GITZ_ENV
# 017   GITZ_ENV in a team: a second clone, an edit through git, gitz status, gitz rekey
# 018   GITZ_ENV is automatic: git commit encrypts, git pull / checkout decrypt, changes of
#       the plain file which are in no commit are never overwritten
#

REVERSE="$(printf '\033[7m')"
RESET="$(printf '\033[0m')"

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

_ROOT="$(cd "${_DIR}/.." && pwd)"

if [[ -z "$(ls "${_ROOT}"/bin/*/gitz 2> /dev/null)" ]]; then
  echo "${0} error: the gitz binary is not compiled (looked for >${_ROOT}/bin/*/gitz<), run: /bin/bash compile.sh"
  exit 1
fi

echo "Starting test suite..."

# from here first failing test stops the whole script
set -e

echo "${REVERSE}cargo test${RESET}"
cargo test --manifest-path "${_ROOT}/Cargo.toml"

echo "${REVERSE}tests/001/test.sh${RESET}"
/bin/bash "${_DIR}/001/test.sh"

echo "${REVERSE}tests/002/test.sh${RESET}"
/bin/bash "${_DIR}/002/test.sh"

echo "${REVERSE}tests/003/test.sh${RESET}"
/bin/bash "${_DIR}/003/test.sh"

echo "${REVERSE}tests/004/test.sh${RESET}"
/bin/bash "${_DIR}/004/test.sh"

echo "${REVERSE}tests/005/test.sh${RESET}"
/bin/bash "${_DIR}/005/test.sh"

echo "${REVERSE}tests/006/test.sh${RESET}"
/bin/bash "${_DIR}/006/test.sh"

echo "${REVERSE}tests/007/test.sh${RESET}"
/bin/bash "${_DIR}/007/test.sh"

echo "${REVERSE}tests/008/test.sh${RESET}"
/bin/bash "${_DIR}/008/test.sh"

echo "${REVERSE}tests/009/test.sh${RESET}"
/bin/bash "${_DIR}/009/test.sh"

echo "${REVERSE}tests/010/test.sh${RESET}"
/bin/bash "${_DIR}/010/test.sh"

echo "${REVERSE}tests/011/test.sh${RESET}"
/bin/bash "${_DIR}/011/test.sh"

echo "${REVERSE}tests/012/test.sh${RESET}"
/bin/bash "${_DIR}/012/test.sh"

echo "${REVERSE}tests/013/test.sh${RESET}"
/bin/bash "${_DIR}/013/test.sh"

echo "${REVERSE}tests/014/test.sh${RESET}"
/bin/bash "${_DIR}/014/test.sh"

echo "${REVERSE}tests/015/test.sh${RESET}"
/bin/bash "${_DIR}/015/test.sh"

echo "${REVERSE}tests/016/test.sh${RESET}"
/bin/bash "${_DIR}/016/test.sh"

echo "${REVERSE}tests/017/test.sh${RESET}"
/bin/bash "${_DIR}/017/test.sh"

echo "${REVERSE}tests/018/test.sh${RESET}"
/bin/bash "${_DIR}/018/test.sh"

cat <<EEE

    🎉 All tests passed!

EEE
