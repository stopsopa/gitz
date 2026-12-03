#
# Test 015: symbolic links in gitz add: never followed, never listed, always said.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/015/test.sh
#
# Ephemeral files (listed in tests/015/.gitignore): tmp/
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

# a directory with a file, a link to a directory, a link to a file, a link out of the
# repository and a link to nothing
mkdir -p "${WORK}/a/doc" "${WORK}/a/dir_with_links" "${WORK}/outside"
printf 'd\n' > "${WORK}/a/doc/readme.txt"
printf 'f\n' > "${WORK}/a/dir_with_links/file.txt"
printf 'o\n' > "${WORK}/outside/secret.txt"
(
  cd "${WORK}/a/dir_with_links" || exit 1
  ln -s ../doc doc
  ln -s ../doc/readme.txt link-to-file.txt
  ln -s ../../outside/secret.txt link-outside.txt
  ln -s nothing-here broken
) || fail "can't create the links"

COMMAND='cd "${WORK}/a" && gitz add dir_with_links'
EXPECTED_STDOUT="skipped, a symbolic link (-> nothing-here): dir_with_links/broken
    git stores only the link, there is nothing to encrypt
    it points to nothing which exists
skipped, a symbolic link (-> ../doc): dir_with_links/doc
    git stores only the link, there is nothing to encrypt
    to encrypt what it points to: gitz add \"doc\"   (from the root of the repository)
skipped, a symbolic link (-> ../../outside/secret.txt): dir_with_links/link-outside.txt
    git stores only the link, there is nothing to encrypt
    it points outside of this repository: those files are not in this git, gitz can't encrypt them
skipped, a symbolic link (-> ../doc/readme.txt): dir_with_links/link-to-file.txt
    git stores only the link, there is nothing to encrypt
    to encrypt what it points to: gitz add \"doc/readme.txt\"   (from the root of the repository)
.git/info/attributes updated (\"* filter=gitz\" and the listed files)
added to gitz.sh: dir_with_links/file.txt
nothing was staged, that is yours to do: git add gitz.sh and the added files (git encrypts a listed file when it is staged)"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a directory with links: the file is added, every link is skipped with what it points to and why"

COMMAND='cd "${WORK}/a" && sed -n "/^GITZ_LIST=(/,/^)/p" gitz.sh; git add gitz.sh dir_with_links/file.txt; kind a :dir_with_links/file.txt; kind a :doc/readme.txt'
EXPECTED_STDOUT='GITZ_LIST=(
    "dir_with_links/file.txt"
)
lines
missing'
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the list has only the file: no link, and nothing of what the links point to"

# a link given by its own name: the same message, not an error
COMMAND='cd "${WORK}/a" && gitz add dir_with_links/link-to-file.txt dir_with_links/doc; echo "exit code: ${?}"; grep -c "link-to-file" gitz.sh'
EXPECTED_STDOUT="skipped, a symbolic link (-> ../doc/readme.txt): dir_with_links/link-to-file.txt
    git stores only the link, there is nothing to encrypt
    to encrypt what it points to: gitz add \"doc/readme.txt\"   (from the root of the repository)
skipped, a symbolic link (-> ../doc): dir_with_links/doc
    git stores only the link, there is nothing to encrypt
    to encrypt what it points to: gitz add \"doc\"   (from the root of the repository)
nothing to add (symbolic links are skipped)
exit code: 0
0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "links given by name: skipped the same way, exit code 0, the list is not changed"

# what the message proposes works
COMMAND='cd "${WORK}/a" && gitz add "doc" | grep "^added to"; git add gitz.sh doc; kind a :doc/readme.txt'
EXPECTED_STDOUT="added to gitz.sh: doc/readme.txt
lines"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the command from the message adds what the link points to, under its real path"

# the links themselves can be committed like any other file: git stores the path they point to
COMMAND='cd "${WORK}/a" && git add dir_with_links && git commit -q -m "links" 2>&1; git cat-file -p HEAD:dir_with_links/doc; echo; git ls-tree HEAD dir_with_links/doc | cut -d " " -f 1; git status --short && echo "clean"'
EXPECTED_STDOUT="gitz: committed encrypted: dir_with_links/file.txt, doc/readme.txt
../doc
120000
clean"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "git commits the links as links (the path they point to, plain); no warning about plain files next to encrypted ones for them"

# a directory which has only links
mkdir -p "${WORK}/a/only_links"
( cd "${WORK}/a/only_links" && ln -s ../doc again ) || fail "can't create the link"

COMMAND='cd "${WORK}/a" && gitz add only_links | tail -n 1'
EXPECTED_STDOUT="nothing to add (symbolic links are skipped)"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a directory with nothing but links: nothing to add, not an error"
