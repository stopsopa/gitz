#
# Test 010: example/auto.sh: the whole guide of the example as one script, with a private ssh-agent.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/010/test.sh
#
# Ephemeral files (listed in tests/010/.gitignore): tmp/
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

# auto.sh works in example/tmp and uses the agent of SSH_AUTH_SOCK: here the private one of
# this test (_lib.sh), so the agent of the developer is never touched. Its output is kept in
# tmp/auto.log.
COMMAND='/bin/bash "${_ROOT}/example/auto.sh" > "${WORK}/auto.log" 2>&1; echo "exit code: ${?}"; grep -c "^=========================== step " "${WORK}/auto.log"; grep "steps passed" "${WORK}/auto.log" | tr -s " "; grep "auto.sh error" "${WORK}/auto.log"'
EXPECTED_STDOUT="exit code: 0
30
 all 30 steps passed"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "example/auto.sh: all 30 steps pass"

COMMAND='ssh-add -l 2>&1'
EXPECTED_STDOUT="The agent has no identities."
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "auto.sh ends clean: its keys are out of the agent"

# what it left behind is what the guide promises
COMMAND='cd "${_ROOT}/example/tmp" && git -C remote.git cat-file blob main:.env | head -n 1 | cut -d " " -f 1,2 && sed -n 2p a/.env && cmp a/.env b/.env && echo "a and b have the same plain file"'
EXPECTED_STDOUT="#ssenc1 lines
PASSWORD=correct-horse
a and b have the same plain file"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "left in example/tmp: the remote encrypted, both clones plain"
