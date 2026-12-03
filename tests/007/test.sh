#
# Test 007: git diff, git log -p and merges of encrypted files.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/007/test.sh
#
# Ephemeral files (listed in tests/007/.gitignore): tmp/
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
  printf 'line1\nline2\nline3\nline4\nline5\n' > .env
  gitz init > /dev/null
  gitz add .env > /dev/null && git add gitz.sh .env
  git commit -q -m "secrets" 2> /dev/null
  git push -q -u origin main 2> /dev/null
) || fail "setup of repository a failed"

git clone -q "${WORK}/remote.git" "${WORK}/b" || fail "git clone failed"
( cd "${WORK}/b" && gitz init > /dev/null ) || fail "gitz init in b failed"

# ---------- diffs are plain text ----------

COMMAND='cd "${WORK}/a" && printf "line1\nline2 edited\nline3\nline4\nline5\n" > .env && git diff | grep "^[-+]line"; git add .env && git diff --cached | grep "^[-+]line"; git commit -q -m "edit line2" 2>&1; git log -p -1 --format=%s | grep -E "^edit|^[-+]line"'
EXPECTED_STDOUT="-line2
+line2 edited
-line2
+line2 edited
gitz: committed encrypted: .env
edit line2
-line2
+line2 edited"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "git diff, git diff --cached and git log -p show the plain lines"

# what is stored is not readable: the same diff without the textconv of gitz
COMMAND='cd "${WORK}/a" && git log -p -1 --no-textconv --format=%s | grep -c "line2 edited"; git log -p -1 --no-textconv --format=%s | grep -c "^[-+][A-Za-z0-9_-]\{40,\}$"'
EXPECTED_STDOUT="0
2"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "without textconv the same commit is one encrypted line removed, one added"

COMMAND='cd "${WORK}/a" && key_unload 1; git log -p -1 --format=%s 2>&1 | has "has to be loaded in the ssh-agent" "ssh-add \"${WORK}/keys/key1\"" "line2 edited"; echo "exit code of git log: ${PIPESTATUS[0]}"; key_load 1'
EXPECTED_STDOUT="has to be loaded in the ssh-agent
ssh-add \"${WORK}/keys/key1\"
exit code of git log: 128"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "git log -p without the key: stopped with the ssh-add to run, no plain line is shown"

# ---------- a merge without conflicts: two clones edit different lines ----------

( cd "${WORK}/a" && git push -q 2> /dev/null ) || fail "push from a failed"

COMMAND='cd "${WORK}/b" && printf "line1\nline2\nline3\nline4\nline5 from b\n" > .env && git commit -q -am "edit line5 in b" 2>&1 && git pull --no-rebase --no-edit 2>&1 | has "Auto-merging .env" "CONFLICT"; cat .env; kind b HEAD:.env; git status --short && echo "clean"'
EXPECTED_STDOUT="gitz: committed encrypted: .env
Auto-merging .env
line1
line2 edited
line3
line4
line5 from b
lines
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "pull with a merge: lines edited in two clones are merged, the result is stored encrypted"

COMMAND='cd "${WORK}/b" && git push -q 2>&1; kind remote.git main:.env; stored remote.git main:.env | grep -c "^line"; cd "${WORK}/a" && git pull -q 2>&1; cat .env | tail -n 1'
EXPECTED_STDOUT="gitz: pushed encrypted: .env
lines
0
gitz: decrypted: .env
line5 from b"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the merged version goes to the remote encrypted and comes back to a"

# ---------- a conflict: the same line edited in both clones ----------

(
  cd "${WORK}/a"
  printf 'line1\nline2 edited\nline3 A\nline4\nline5 from b\n' > .env
  git commit -q -am "line3 in a" 2> /dev/null
  git push -q 2> /dev/null
) || fail "push of the conflicting change from a failed"

COMMAND='cd "${WORK}/b" && printf "line1\nline2 edited\nline3 B\nline4\nline5 from b\n" > .env && git commit -q -am "line3 in b" 2>&1 && git pull --no-rebase --no-edit 2>&1 | has "CONFLICT (content): Merge conflict in .env"; cat .env; git status --short'
EXPECTED_STDOUT="gitz: committed encrypted: .env
CONFLICT (content): Merge conflict in .env
line1
line2 edited
<<<<<<< ours
line3 B
=======
line3 A
>>>>>>> theirs
line4
line5 from b
UU .env"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "conflict: the markers are around plain lines, not around encrypted ones"

COMMAND='cd "${WORK}/b" && printf "line1\nline2 edited\nline3 A+B\nline4\nline5 from b\n" > .env && git add .env && git commit -q -m "resolved" 2>&1 && kind b HEAD:.env && git push -q 2>&1; kind remote.git main:.env; git status --short && echo "clean"; ls .git/gitz 2> /dev/null | grep -c merge'
EXPECTED_STDOUT="gitz: committed encrypted: .env
lines
gitz: pushed encrypted: .env
lines
clean
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "conflict resolved: committed and pushed encrypted, no plain temporary file of the merge is left in .git"
