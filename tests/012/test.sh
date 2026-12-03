#
# Test 012: shell/GITZ_EVENT_ADD.sh: the example command for GITZ_EVENT_ADD, which writes added paths to ignore files.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/012/test.sh
#
# Ephemeral files (listed in tests/012/.gitignore): tmp/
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

SCRIPT="${_ROOT}/shell/GITZ_EVENT_ADD.sh"

# ---------- the script by hand, without gitz ----------

mkdir -p "${WORK}/hand"
printf 'node_modules\n# gitz\n.env\n# gitz\ndist\n' > "${WORK}/hand/.prettierignore"
# no "# gitz" section, and no new line at the end
printf 'a\nb' > "${WORK}/hand/.npmignore"
: > "${WORK}/hand/.dockerignore"

COMMAND='cd "${WORK}/hand" && printf "secrets/token.txt\n.env\n./dir with space/f.txt\nb" | /bin/bash "${SCRIPT}"'
EXPECTED_STDOUT=".prettierignore found, paths go between the two lines '# gitz'
.npmignore found, no '# gitz' section: paths go to the end of the file
.dockerignore found, no '# gitz' section: paths go to the end of the file
.eslintignore not found, skipped
.prettierignore ADD secrets/token.txt
.npmignore ADD secrets/token.txt
.dockerignore ADD secrets/token.txt
.npmignore ADD .env
.dockerignore ADD .env
.prettierignore ADD dir with space/f.txt
.npmignore ADD dir with space/f.txt
.dockerignore ADD dir with space/f.txt
.prettierignore ADD b
.dockerignore ADD b"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "one line for each ignore file (found or not), then one line for each addition; a path which is already there is not added"

COMMAND='cd "${WORK}/hand" && cat .prettierignore && echo "---" && cat .npmignore && echo "---" && cat .dockerignore && [[ ! -e .eslintignore ]] && echo "a file which was not there was not created"'
EXPECTED_STDOUT="node_modules
# gitz
.env
secrets/token.txt
dir with space/f.txt
b
# gitz
dist
---
a
b
secrets/token.txt
.env
dir with space/f.txt
---
secrets/token.txt
.env
dir with space/f.txt
b
a file which was not there was not created"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the files: between the two '# gitz' lines, or at the end (also of a file without a new line at its end, and of an empty one)"

COMMAND='cd "${WORK}/hand" && printf "secrets/token.txt\n.env\nb\n" | /bin/bash "${SCRIPT}" | grep -c " ADD "; cksum < .prettierignore > "${WORK}/sum.after"; printf "secrets/token.txt\n" | /bin/bash "${SCRIPT}" > /dev/null; cksum < .prettierignore | cmp - "${WORK}/sum.after" && echo "nothing changed"'
EXPECTED_STDOUT="0
nothing changed"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the same paths again: nothing is added, the files are not touched"

# ---------- one "# gitz" line, three of them ----------

printf 'x\n# gitz\ny\n' > "${WORK}/hand/.eslintignore"
cp "${WORK}/hand/.npmignore" "${WORK}/npmignore.before"

COMMAND='cd "${WORK}/hand" && printf "new/file.txt\n" | /bin/bash "${SCRIPT}" 2>&1 | grep -E "error|ADD" | sed "s#^.*GITZ_EVENT_ADD.sh error#GITZ_EVENT_ADD.sh error#"; echo "exit code: ${PIPESTATUS[1]}"; cmp .npmignore "${WORK}/npmignore.before" && echo "no file was changed"'
EXPECTED_STDOUT="GITZ_EVENT_ADD.sh error: file >.eslintignore< has >1< lines ># gitz<: exactly 2 are allowed (the paths go between them), or none (the paths go to the end of the file). Nothing was changed in any file
exit code: 1
no file was changed"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a file with one '# gitz' line: a clear error, exit code 1, before anything is changed in any file"

printf '# gitz\n# gitz\nx\n# gitz\n' > "${WORK}/hand/.eslintignore"

COMMAND='cd "${WORK}/hand" && printf "new/file.txt\n" | /bin/bash "${SCRIPT}" 2>&1 | grep -c "has >3< lines ># gitz<"; echo "exit code: ${PIPESTATUS[1]}"'
EXPECTED_STDOUT="1
exit code: 1"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a file with three '# gitz' lines: the same error"

rm "${WORK}/hand/.eslintignore"

mkdir -p "${WORK}/empty"

COMMAND='cd "${WORK}/empty" && printf "x\n" | /bin/bash "${SCRIPT}" | tail -n 1 | sed "s#${WORK}/empty#DIR#"; ls -A | wc -l | tr -d " "'
EXPECTED_STDOUT="none of the 4 ignore files exists in >DIR<, nothing to do
0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "no ignore file at all: nothing to do, nothing is created, exit code 0"

# ---------- through gitz: GITZ_EVENT_ADD ----------

key_load 1
new_remote
new_repo a

mkdir -p "${WORK}/a/secrets/deep"
printf 'A=1\n' > "${WORK}/a/.env"
printf 't\n' > "${WORK}/a/secrets/token.txt"
printf 'd\n' > "${WORK}/a/secrets/deep/d.txt"
printf 'node_modules\n# gitz\n# gitz\n' > "${WORK}/a/.prettierignore"
printf 'node_modules\n' > "${WORK}/a/.dockerignore"

export GITZ_EVENT_ADD="/bin/bash ${SCRIPT}"

COMMAND='cd "${WORK}/a" && gitz add .env | sed -n "/=== start ===/,/=== end ===/p" | grep "^stdout: .* ADD "'
EXPECTED_STDOUT="stdout: .prettierignore ADD .env
stdout: .dockerignore ADD .env"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz add of a file: the script writes its path to the ignore files which exist"

# a directory: one line for each of its files, as gitz.sh has them
COMMAND='cd "${WORK}/a" && gitz add secrets | grep "^stdout: .* ADD "; cat .prettierignore && echo "---" && cat .dockerignore'
EXPECTED_STDOUT="stdout: .prettierignore ADD secrets/deep/d.txt
stdout: .dockerignore ADD secrets/deep/d.txt
stdout: .prettierignore ADD secrets/token.txt
stdout: .dockerignore ADD secrets/token.txt
node_modules
# gitz
.env
secrets/deep/d.txt
secrets/token.txt
# gitz
---
node_modules
.env
secrets/deep/d.txt
secrets/token.txt"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz add of a directory: every file of it goes to the ignore files, as gitz.sh has it"

# The script works in the directory gitz add was run in, with the files as they are written
# in IGNORE_FILES: in a subdirectory which has none of them it has nothing to do.
printf 's\n' > "${WORK}/a/secrets/deep/sub.txt"

COMMAND='cd "${WORK}/a/secrets/deep" && gitz add sub.txt | grep "^stdout: " | tail -n 1 | sed "s#$(pwd -P)#DIR#"; grep -c "sub.txt" "${WORK}/a/.prettierignore"; ls -A | grep -c ignore'
EXPECTED_STDOUT="stdout: none of the 4 ignore files exists in >DIR<, nothing to do
0
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "gitz add from a subdirectory: the script looks for the ignore files there (relative paths), finds none, creates none"

# a broken ignore file makes the script fail: that is the exit code of gitz add (the file stays added)
printf '# gitz\n' >> "${WORK}/a/.dockerignore"
printf 'l\n' > "${WORK}/a/last.txt"

COMMAND='cd "${WORK}/a" && gitz add last.txt > "${WORK}/out.txt" 2>&1; echo "exit code: ${?}"; grep -c "^stderr: .*has >1< lines ># gitz<" "${WORK}/out.txt"; kind a :last.txt; grep -c "last.txt" .prettierignore'
EXPECTED_STDOUT="exit code: 1
1
lines
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "a broken ignore file: the script ends with 1, gitz add ends with 1, the file stays added and encrypted, no ignore file was changed"
