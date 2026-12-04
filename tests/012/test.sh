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

# The two lists of the script, given from outside for the first part of the test: four ignore
# files, and every added file whatever its extension. Their defaults are tested further down.
export GITZ_IGNORE_FILES=".prettierignore:.npmignore:.dockerignore:.eslintignore"
export GITZ_EXTENSIONS=""

# ---------- the script by hand, without gitz ----------

mkdir -p "${WORK}/hand"
printf 'node_modules\n# gitz\n.env\n# gitz\ndist\n' > "${WORK}/hand/.prettierignore"
# no "# gitz" section, and no new line at the end
printf 'a\nb' > "${WORK}/hand/.npmignore"
: > "${WORK}/hand/.dockerignore"

COMMAND='cd "${WORK}/hand" && printf "secrets/token.txt\n.env\n./dir with space/f.txt\nb" | /bin/bash "${SCRIPT}"'
EXPECTED_STDOUT="GITZ_IGNORE_FILES=>.prettierignore:.npmignore:.dockerignore:.eslintignore<
GITZ_EXTENSIONS=>< (empty: every added file)
.prettierignore found, paths go between the two lines '# gitz'
.npmignore found, no '# gitz' section: the two lines '# gitz' are added at its end, paths go between them
.dockerignore found, no '# gitz' section: the two lines '# gitz' are added at its end, paths go between them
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
test "the two lists, one line for each ignore file (found or not), then one line for each addition; a path which is already there is not added"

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
# gitz
secrets/token.txt
.env
dir with space/f.txt
# gitz
---
# gitz
secrets/token.txt
.env
dir with space/f.txt
b
# gitz
a file which was not there was not created"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the files: between the two '# gitz' lines; a file without them gets the two lines at its end, once (also a file without a new line at its end, and an empty one)"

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
EXPECTED_STDOUT="GITZ_EVENT_ADD.sh error: file >.eslintignore< has >1< lines ># gitz<: exactly 2 are allowed (the paths go between them), or none (the two lines are added at the end of the file, the paths go between them). Nothing was changed in any file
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

# ---------- GITZ_EXTENSIONS: only files with these extensions ----------

mkdir -p "${WORK}/ext"
: > "${WORK}/ext/.prettierignore"
: > "${WORK}/ext/.npmignore"

# nothing given from outside: the defaults of the script
COMMAND='cd "${WORK}/ext" && unset GITZ_IGNORE_FILES GITZ_EXTENSIONS && printf "config/secret.json\n.env\nsrc/a.ts\nsrc/b.tsx\nsrc/c.js\nsrc/d.jsx\nnotes.ts.bak\nREADME.md\n" | /bin/bash "${SCRIPT}"; echo "---"; cat .prettierignore; wc -c < .npmignore | tr -d " "'
EXPECTED_STDOUT="GITZ_IGNORE_FILES=>.prettierignore<
GITZ_EXTENSIONS=>.json:.ts:.js:.tsx:.jsx<
.prettierignore found, no '# gitz' section: the two lines '# gitz' are added at its end, paths go between them
.prettierignore ADD config/secret.json
SKIP .env (its extension is not in GITZ_EXTENSIONS)
.prettierignore ADD src/a.ts
.prettierignore ADD src/b.tsx
.prettierignore ADD src/c.js
.prettierignore ADD src/d.jsx
SKIP notes.ts.bak (its extension is not in GITZ_EXTENSIONS)
SKIP README.md (its extension is not in GITZ_EXTENSIONS)
---
# gitz
config/secret.json
src/a.ts
src/b.tsx
src/c.js
src/d.jsx
# gitz
0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the defaults: only .prettierignore, only .json .ts .js .tsx .jsx; every other added file is skipped with a line"

# both lists from outside, like an export in the shell: another file, other extensions
COMMAND='cd "${WORK}/ext" && printf "x.md\nsrc/a.ts\nphoto.PNG\n" | GITZ_IGNORE_FILES=".npmignore::.missing:" GITZ_EXTENSIONS=".md:.png" /bin/bash "${SCRIPT}"; echo "---"; cat .npmignore'
EXPECTED_STDOUT="GITZ_IGNORE_FILES=>.npmignore::.missing:<
GITZ_EXTENSIONS=>.md:.png<
.npmignore found, no '# gitz' section: the two lines '# gitz' are added at its end, paths go between them
.missing not found, skipped
.npmignore ADD x.md
SKIP src/a.ts (its extension is not in GITZ_EXTENSIONS)
SKIP photo.PNG (its extension is not in GITZ_EXTENSIONS)
---
# gitz
x.md
# gitz"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "GITZ_IGNORE_FILES and GITZ_EXTENSIONS from outside (lists separated with ':', an empty element is not an element, upper case is another extension)"

# GITZ_IGNORE_FILES defined and empty: nowhere to write
COMMAND='cd "${WORK}/ext" && cksum < .prettierignore > "${WORK}/ext.sum" && printf "src/z.ts\n" | GITZ_IGNORE_FILES="" /bin/bash "${SCRIPT}"; echo "exit code: ${?}"; printf "src/z.ts\n" | GITZ_IGNORE_FILES=":::" /bin/bash "${SCRIPT}" | tail -n 1 | cut -c1-27; cksum < .prettierignore | cmp - "${WORK}/ext.sum" && echo "nothing was written"'
EXPECTED_STDOUT="GITZ_IGNORE_FILES=><
GITZ_EXTENSIONS=>< (empty: every added file)
GITZ_IGNORE_FILES is empty: there is no ignore file to write to, nothing was done. Give it a list separated with ':', e.g. GITZ_IGNORE_FILES=\".prettierignore:.eslintignore\"
exit code: 0
GITZ_IGNORE_FILES is empty:
nothing was written"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "GITZ_IGNORE_FILES empty (or only separators): a clear message, exit code 0, nothing is written"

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
# gitz
.env
secrets/deep/d.txt
secrets/token.txt
# gitz"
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

# The two lists for one repository: in its .git/.env. gitz doesn't read these two variables
# itself, but it takes every GITZ_* variable of the env file and the script gets them.
cat <<EEE > "${WORK}/a/.git/.env"
GITZ_IGNORE_FILES=".dockerignore"
GITZ_EXTENSIONS=".txt"
EEE
printf 'e\n' > "${WORK}/a/from-env-file.txt"
printf '{}\n' > "${WORK}/a/from-env-file.json"

COMMAND='cd "${WORK}/a" && gitz add from-env-file.txt from-env-file.json | grep -E "found and imported|^stdout: (GITZ_|.* ADD |SKIP)" | sed "s#${WORK}/a/##"; gitz --env 2> /dev/null | grep -E "IGNORE|EXTENSIONS"; rm .git/.env'
EXPECTED_STDOUT=".git/.env found and imported: GITZ_IGNORE_FILES, GITZ_EXTENSIONS
stdout: GITZ_IGNORE_FILES=>.dockerignore<
stdout: GITZ_EXTENSIONS=>.txt<
stdout: .dockerignore ADD from-env-file.txt
stdout: SKIP from-env-file.json (its extension is not in GITZ_EXTENSIONS)
GITZ_IGNORE_FILES=.dockerignore
GITZ_EXTENSIONS=.txt"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "GITZ_IGNORE_FILES and GITZ_EXTENSIONS in .git/.env of the repository: they win over the shell and reach the script; gitz --env lists them"

# (.dockerignore has its two "# gitz" lines by now: one more makes three)
# a broken ignore file makes the script fail: that is the exit code of gitz add (the file stays added)
printf '# gitz\n' >> "${WORK}/a/.dockerignore"
printf 'l\n' > "${WORK}/a/last.txt"

COMMAND='cd "${WORK}/a" && gitz add last.txt > "${WORK}/out.txt" 2>&1; echo "exit code: ${?}"; grep -c "^stderr: .*has >3< lines ># gitz<" "${WORK}/out.txt"; grep -c "last.txt" gitz.sh; grep -c "last.txt" .prettierignore'
EXPECTED_STDOUT="exit code: 1
1
1
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "a broken ignore file: the script ends with 1, gitz add ends with 1, the file stays on the list, no ignore file was changed"
