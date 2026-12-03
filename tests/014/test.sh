#
# Test 014: the env file .env in the root of a repository: read when there is no .git/.env, and not when git tracks it.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/014/test.sh
#
# Ephemeral files (listed in tests/014/.gitignore): tmp/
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

printf 'echo "event from the shell"\n' > "${WORK}/from-shell.sh"
printf 'echo "event from the env file, in $(basename "${PWD}"), root $(basename "${GITZ_ROOT}")"\ncat > /dev/null\n' > "${WORK}/from-file.sh"

export GITZ_EVENT_ADD="/bin/bash ${WORK}/from-shell.sh"

# ---------- .env in the root, no .git/.env ----------

# the .env of a project has other things in it too: only the variables of gitz are taken
cat <<EEE > "${WORK}/a/.env"
DATABASE_URL=postgres://localhost/app
export GITZ_EVENT_ADD="/bin/bash ${WORK}/from-file.sh"
PORT=8080
EEE

COMMAND='cd "${WORK}/a" && echo "1" > one.txt && gitz add one.txt | grep -E "found|^stdout"'
EXPECTED_STDOUT="${WORK}/a/.env found and imported: GITZ_EVENT_ADD
stdout: event from the env file, in a, root a"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test ".env in the root: said in the first line of the command, its GITZ_EVENT_ADD wins over the one of the shell"

COMMAND='cd "${WORK}/a" && mkdir -p sub && echo "2" > sub/two.txt && cd sub && gitz add two.txt | grep -E "found|^stdout"'
EXPECTED_STDOUT="${WORK}/a/.env found and imported: GITZ_EVENT_ADD
stdout: event from the env file, in sub, root a"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "from a subdirectory: .env of the root of the repository is the one, the event runs in the directory gitz add was run in"

COMMAND='cd "${WORK}/a" && gitz --env; gitz --env export 2> /dev/null | grep -c "^export GITZ_"'
EXPECTED_STDOUT="GITZ_SSH_KEY=${KEY1}
GITZ_EVENT_ADD='/bin/bash ${WORK}/from-file.sh'
GITZ_CHECK_RESTART=false
GITZ_TEMPLATE=${_ROOT}/gitz.template.sh
4"
EXPECTED_STDERR="# ${WORK}/a/.env found and imported: GITZ_EVENT_ADD"
EXPECTED_CODE="0"
test "--env: only the variables of gitz (nothing else of that .env), where they came from on stderr"

COMMAND='cd "${WORK}/a" && gitz --help | sed -n "/^GITZ_EVENT_ADD:/,/used by gitz/p" | tail -n 4; gitz --help | sed -n "/^GITZ_CONFIRM:/,/used by gitz/p" | tail -n 2'
EXPECTED_STDOUT="    default       : ><
    shell         : >/bin/bash ${WORK}/from-shell.sh<
    .env          : >/bin/bash ${WORK}/from-file.sh<
    used by gitz  : >/bin/bash ${WORK}/from-file.sh<
    .env          : ><
    used by gitz  : >true<"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--help: every variable has a line named .env between shell and used by gitz"

# quotes, a comment after a value, no expansion: the file is read by gitz, not by a shell
cat <<'EEE' > "${WORK}/a/.env"
GITZ_CONFIRM=false   # a comment after the value
GITZ_RELEASES='single $quoted #value'
GITZ_TEMPLATE="double \"quoted\" ${NOT_EXPANDED}"
EEE

COMMAND='cd "${WORK}/a" && gitz --env 2> /dev/null | grep -E "CONFIRM|RELEASES|TEMPLATE"'
EXPECTED_STDOUT='GITZ_TEMPLATE='"'"'double "quoted" ${NOT_EXPANDED}'"'"'
GITZ_RELEASES='"'"'single $quoted #value'"'"'
GITZ_CONFIRM=false'
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the format of the file: quotes, a comment after a value, nothing is expanded"

# ---------- a .env which has nothing for gitz ----------

printf 'DATABASE_URL=x\n' > "${WORK}/a/.env"

COMMAND='cd "${WORK}/a" && gitz status | head -n 1 | cut -c1-12; echo "3" > three.txt && gitz add three.txt | grep "^stdout"; gitz --env 2>&1 | grep "^#"'
EXPECTED_STDOUT="ok   gitz.sh
stdout: event from the shell
# ${WORK}/a/.env found, nothing in it is a variable of gitz"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a .env with nothing of gitz in it: no line at the commands, the shell is used; --env still says that the file was found"

# ---------- a .env which git tracks is not read ----------

new_repo b
( cd "${WORK}/b" && gitz init > /dev/null ) || fail "gitz init in b failed"
cat <<EEE > "${WORK}/b/.env"
GITZ_EVENT_ADD="/bin/bash ${WORK}/from-file.sh"
EEE
( cd "${WORK}/b" && git add .env && git commit -q -m "a .env which comes with the repository" 2> /dev/null ) || fail "commit in b failed"

COMMAND='cd "${WORK}/b" && echo "1" > one.txt && gitz add one.txt | grep -E "tracked|^stdout"; gitz --env 2>&1 | grep -E "^#|EVENT"'
EXPECTED_STDOUT="${WORK}/b/.env is tracked by git: it is NOT read (a file which comes with a clone must not configure gitz). Use .git/.env
stdout: event from the shell
# ${WORK}/b/.env is tracked by git: it is NOT read (a file which comes with a clone must not configure gitz). Use .git/.env
GITZ_EVENT_ADD='/bin/bash ${WORK}/from-shell.sh'"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a .env which is tracked by git is not read, and that is said: a cloned repository can't define a command which gitz runs"

# the same content in .git/.env (never cloned) is fine
COMMAND='cd "${WORK}/b" && cp .env .git/.env && echo "2" > two.txt && gitz add two.txt | grep -E "found|tracked|^stdout"'
EXPECTED_STDOUT="${WORK}/b/.git/.env found and imported: GITZ_EVENT_ADD
stdout: event from the env file, in b, root b"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the same lines in .git/.env are used"

# ---------- outside of a repository: .env of the current directory ----------

mkdir -p "${WORK}/plain"
printf 'GITZ_CONFIRM=false\n' > "${WORK}/plain/.env"

COMMAND='cd "${WORK}/plain" && GIT_CEILING_DIRECTORIES="${WORK}" gitz --env 2>&1 | grep -E "^#|CONFIRM"'
EXPECTED_STDOUT="# ${WORK}/plain/.env found and imported: GITZ_CONFIRM
GITZ_CONFIRM=false"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a directory which is not a repository: its .env is read"
