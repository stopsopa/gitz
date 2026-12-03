#
# Test 013: the env file .git/.env of a repository: it wins over the shell, for gitz and for git; gitz --env.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/013/test.sh
#
# Ephemeral files (listed in tests/013/.gitignore): tmp/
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
key_load 2
new_remote
new_repo a
( cd "${WORK}/a" && gitz init > /dev/null ) || fail "gitz init failed"

# two commands for the event which only say who they are
printf 'echo "event from the shell"\n' > "${WORK}/from-shell.sh"
printf 'echo "event from the env file, in $(basename "${PWD}"), root $(basename "${GITZ_ROOT}")"\ncat > /dev/null\n' > "${WORK}/from-file.sh"

# what every repository of this "machine" gets, like an export in ~/.zshrc
export GITZ_EVENT_ADD="/bin/bash ${WORK}/from-shell.sh"

# ---------- no env file: only the shell, and nothing is said ----------

COMMAND='cd "${WORK}/a" && echo "1" > one.txt && gitz add one.txt | grep -E "found|^stdout"; gitz --env'
EXPECTED_STDOUT="stdout: event from the shell
GITZ_SSH_KEY=${KEY1}
GITZ_EVENT_ADD='/bin/bash ${WORK}/from-shell.sh'
GITZ_CHECK_RESTART=false
GITZ_TEMPLATE=${_ROOT}/gitz.template.sh"
EXPECTED_STDERR="# no env file (.git/.env, .env): only what the shell defines"
EXPECTED_CODE="0"
test "no env file: nothing is said, gitz carries on with the shell; --env lists what the shell defines"

# ---------- .git/.env ----------

cat <<EEE > "${WORK}/a/.git/.env"
# comments and things which are not for gitz are ignored
SOMETHING_ELSE=1
export GITZ_EVENT_ADD="/bin/bash ${WORK}/from-file.sh"
EEE

COMMAND='cd "${WORK}/a" && echo "2" > two.txt && gitz add two.txt | grep -E "found|^stdout"'
EXPECTED_STDOUT="${WORK}/a/.git/.env found and imported: GITZ_EVENT_ADD
stdout: event from the env file, in a, root a"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test ".git/.env: said in the first line of the command, its GITZ_EVENT_ADD wins over the one of the shell"

# from a subdirectory: the env file of the repository is found, the event runs where gitz add was run
COMMAND='cd "${WORK}/a" && mkdir -p sub && echo "3" > sub/three.txt && cd sub && gitz add three.txt | grep -E "found|^stdout"'
EXPECTED_STDOUT="${WORK}/a/.git/.env found and imported: GITZ_EVENT_ADD
stdout: event from the env file, in sub, root a"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "from a subdirectory: .git/.env of the repository is found, the event runs in the directory gitz add was run in"

# ---------- gitz --env ----------

# stdout: only the variables. Which file they came from: stderr
COMMAND='cd "${WORK}/a" && gitz --env'
EXPECTED_STDOUT="GITZ_SSH_KEY=${KEY1}
GITZ_EVENT_ADD='/bin/bash ${WORK}/from-file.sh'
GITZ_CHECK_RESTART=false
GITZ_TEMPLATE=${_ROOT}/gitz.template.sh"
EXPECTED_STDERR="# ${WORK}/a/.git/.env found and imported: GITZ_EVENT_ADD"
EXPECTED_CODE="0"
test "--env: the variables after the env file was applied on stdout, where they came from on stderr"

COMMAND='cd "${WORK}/a" && gitz --env export 2> /dev/null | grep EVENT; eval "$(gitz --env export 2> /dev/null)"; echo "after eval: ${GITZ_EVENT_ADD}"'
EXPECTED_STDOUT="export GITZ_EVENT_ADD='/bin/bash ${WORK}/from-file.sh'
after eval: /bin/bash ${WORK}/from-file.sh"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--env export: ready for eval, the shell then has what gitz uses"

COMMAND='cd "${WORK}/a" && gitz --help | sed -n "/^GITZ_EVENT_ADD:/,/used by gitz/p" | tail -n 4; gitz --help | grep "^Here: "'
EXPECTED_STDOUT="    default       : ><
    shell         : >/bin/bash ${WORK}/from-shell.sh<
    .git/.env     : >/bin/bash ${WORK}/from-file.sh<
    used by gitz  : >/bin/bash ${WORK}/from-file.sh<
Here: ${WORK}/a/.git/.env found and imported: GITZ_EVENT_ADD"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--help: shell / .git/.env / used by gitz for that variable, and which env file is used here"

# every variable has the line of the file when a file was found, also the ones the file doesn't define
COMMAND='cd "${WORK}/a" && gitz --help | sed -n "/^GITZ_CONFIRM:/,/used by gitz/p" | tail -n 4; gitz --help | grep -c "^    .git/.env     : >"; gitz --help | grep -c "^[A-Z_]*:$"; cd "${WORK}" && GIT_CEILING_DIRECTORIES="${WORK}" gitz --help | grep -c "\.env  *: >"'
EXPECTED_STDOUT="    default       : >true<
    shell         : ><
    .git/.env     : ><
    used by gitz  : >true<
7
7
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "--help: with an env file every variable has the line .git/.env (empty when the file doesn't define it); without an env file no variable has it"

# every command a person calls starts with the line; --version is one exact line (gitz --update reads it)
COMMAND='cd "${WORK}/a" && gitz status | head -n 1; gitz verify | head -n 1; gitz --version'
EXPECTED_STDOUT="${WORK}/a/.git/.env found and imported: GITZ_EVENT_ADD
${WORK}/a/.git/.env found and imported: GITZ_EVENT_ADD
gitz dev"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "status and verify start with the line about the env file, --version doesn't"

# ---------- .git/.env is the first one: .env is then not looked at ----------

cat <<EEE > "${WORK}/a/.env"
GITZ_EVENT_ADD="/bin/bash ${WORK}/from-shell.sh --this-is-dot-env"
GITZ_CONFIRM=false
EEE

COMMAND='cd "${WORK}/a" && gitz --env 2>&1 | grep -E "EVENT|CONFIRM|^#"'
EXPECTED_STDOUT="# ${WORK}/a/.git/.env found and imported: GITZ_EVENT_ADD
GITZ_EVENT_ADD='/bin/bash ${WORK}/from-file.sh'"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "both files exist: .git/.env is read, nothing is taken from .env"

rm "${WORK}/a/.env"

# ---------- an empty value switches a variable off in this repository ----------

cat <<EEE > "${WORK}/a/.git/.env"
GITZ_EVENT_ADD=
EEE

COMMAND='cd "${WORK}/a" && echo "4" > four.txt && gitz add four.txt | grep -E "found|^stdout|====" ; gitz --env 2>&1 | grep -c EVENT'
EXPECTED_STDOUT="${WORK}/a/.git/.env found and imported: GITZ_EVENT_ADD
1"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "GITZ_EVENT_ADD= in .git/.env: the event of the shell is not run in this repository (--env has it only in the line of stderr)"

# ---------- the key of one repository: git has to see it too ----------

new_repo k
( cd "${WORK}/k" && gitz init > /dev/null ) || fail "gitz init in k failed"

# this repository uses key2 while the shell says key1
cat <<EEE > "${WORK}/k/.git/.env"
GITZ_SSH_KEY="${KEY2}"
GITZ_EVENT_ADD=
EEE

COMMAND='cd "${WORK}/k" && echo "5" > five.txt && gitz add five.txt | grep -E "found|^added to"; git add gitz.sh five.txt; [[ "$(keys_of k :five.txt)" == "${FP2}" ]] && echo "encrypted for key2"; echo "6" >> five.txt && git add five.txt && git commit -q -m "five" 2>&1 | grep -c "committed encrypted"; [[ "$(keys_of k HEAD:five.txt)" == "${FP2}" ]] && echo "git add used key2 too"; git status --short && echo "clean"'
EXPECTED_STDOUT="${WORK}/k/.git/.env found and imported: GITZ_SSH_KEY, GITZ_EVENT_ADD
added to gitz.sh: five.txt
encrypted for key2
1
git add used key2 too
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "GITZ_SSH_KEY in .git/.env: gitz, and the filter and the hook which git starts, all use the key of this repository"

COMMAND='cd "${WORK}/k" && gitz --env nonsense 2>&1'
EXPECTED_STDOUT="gitz error: --env takes nothing or 'export': gitz --env, gitz --env export"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "--env: wrong argument"
