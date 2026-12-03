#
# The guide SUMMARY.md as one script: every command of the guide, a check after each.
# Run it by hand to see whether gitz still does what it promises and, if not, in which step
# it broke. It walks the main paths: init, add, push, a second clone, the guards, rekey.
#
# HOW TO RUN (from the root of the repository, pwd doesn't matter)
#
#     /bin/bash compile.sh
#     /bin/bash example/auto.sh
#
#   with another binary:
#
#     GITZ_BINARY=/path/to/gitz /bin/bash example/auto.sh
#
#   with a private ssh-agent, never touching yours (this is what the pipeline runs):
#
#     /bin/bash tests/010/test.sh
#
# Success: "all 31 steps passed", exit code 0. Failure: the first check which fails prints
# ".../auto.sh error: step N: what was expected and what was found" and ends with exit code 1.
#
# WARNING: it uses the ssh-agent of your terminal (SSH_AUTH_SOCK): it loads the two keys it
# generates (example/tmp/keys/key and key2, labels gitz-example-key and gitz-example-key2) and
# takes them out again, at the beginning and at the end. Your other keys are not touched.
# After a failure the state is left as it is, to look at; the next run starts from scratch.
#
# Everything it creates is in example/tmp/ (ignored by git):
#
#   keys/key, key.pub, key2, key2.pub   two ssh keys without a passphrase
#   remote.git                          a bare repository: "the remote"
#   a                                   a repository, origin = remote.git
#   b                                   a second clone of remote.git
#
# The template of gitz.sh is taken from this repository (GITZ_TEMPLATE=gitz.template.sh): the
# script works without network.
#
# RULES FOR EDITING THIS FILE
#
#  1. Flat: no functions, no loops, nothing sourced, one file. Repeating the same "if" many
#     times is wanted.
#  2. It mirrors SUMMARY.md: the same commands, the same order, the same section titles.
#     A change in the guide is a change here.
#  3. One step is always:
#
#       echo "=========================== step N"
#       echo "what will happen and what is expected"
#
#       OUT="$(the command 2>&1)"
#       STATUS="${?}"                      immediately after the command
#       echo "${OUT}"
#
#       if [[ ... ]]; then                 one "if" for one thing which is checked
#         echo "${0} error: step N: what was expected and what was found, values in >...<"
#         exit 1
#       fi
#
#  4. N is written by hand. After adding or removing a step, number the following ones again
#     (and the "all N steps passed" at the end, and in this comment).
#  5. One "cd" to example/tmp, after it was created. A command of a repository is
#     "(cd a && ...)".
#  6. Check the result itself (what git stores on both sides, the keys in the ssh-agent), not
#     only what the command printed. A command which is expected to fail: check its exit code,
#     its message, and that nothing changed.
#  7. Nothing generated is hardcoded: fingerprints come from the key files (KEY, KEY2).
#  8. No questions, no waiting.
#  9. It ends clean: the keys of the example out of the ssh-agent.
#
# An encrypted file in the checks: first line "#ssenc1 lines ..." (text) or "#ssenc1 blob ..."
# (binary); the line "#slot ssh ssh-ed25519 <fingerprint> ..." says which key opens it.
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

_ROOT="$(cd "${_DIR}/.." && pwd)"

# The gitz binary which is tested. Default: the one compiled here by compile.sh
GITZ_BINARY="${GITZ_BINARY:-$(ls "${_ROOT}"/bin/*/gitz 2> /dev/null | head -n 1)}"

# a relative path is relative to the directory this script was started from
if [[ -n "${GITZ_BINARY}" && "${GITZ_BINARY}" != /* ]]; then
  GITZ_BINARY="$(pwd)/${GITZ_BINARY}"
fi

if [[ ! -x "${GITZ_BINARY}" ]]; then
  echo "${0} error: gitz binary not found GITZ_BINARY=>${GITZ_BINARY}<, compile it: /bin/bash compile.sh"
  exit 1
fi

if [[ -z "${SSH_AUTH_SOCK}" ]]; then
  echo "${0} error: no ssh-agent in this terminal (SSH_AUTH_SOCK is empty), start one: eval \"\$(ssh-agent -s)\""
  exit 1
fi

# git starts the filter and the hooks of gitz by the name "gitz": it has to be the first one in PATH
export PATH="$(dirname "${GITZ_BINARY}"):${PATH}"

if [[ "$(command -v gitz)" != "${GITZ_BINARY}" ]]; then
  echo "${0} error: the gitz of PATH is >$(command -v gitz)<, expected GITZ_BINARY=>${GITZ_BINARY}< (the file has to be called gitz)"
  exit 1
fi

export GITZ_TEMPLATE="${_ROOT}/gitz.template.sh"
export NO_COLOR="1"
# an event of your own shell must not run here (its exit code would become the one of gitz add)
unset GITZ_EVENT_ADD
# gitz status: without the part about the next restart (it is about your machine, not about the example)
export GITZ_CHECK_RESTART="false"

T="${_DIR}/tmp"

# ================================================================
# 1. State 0: keys, a remote, a repository
# ================================================================

echo "=========================== step 1"
echo "state 0: example/tmp is removed and created again, with two ssh keys in it."
echo "Keys of a previous run are taken out of the ssh-agent first. Expected: four key files."

ssh-add -d "${T}/keys/key.pub" > /dev/null 2>&1
ssh-add -d "${T}/keys/key2.pub" > /dev/null 2>&1
rm -rf "${T}"
mkdir -p "${T}/keys"

cd "${T}" || exit 1

OUT="$(ssh-keygen -q -t ed25519 -N "" -C "gitz-example-key" -f keys/key 2>&1 && ssh-keygen -q -t ed25519 -N "" -C "gitz-example-key2" -f keys/key2 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: step 1: ssh-keygen failed with exit code >${STATUS}<"
  exit 1
fi

if [[ ! -f keys/key || ! -f keys/key.pub || ! -f keys/key2 || ! -f keys/key2.pub ]]; then
  echo "${0} error: step 1: expected keys/key, keys/key.pub, keys/key2, keys/key2.pub, found >$(ls keys | tr '\n' ' ')<"
  exit 1
fi

# the fingerprints, the way a person reads them from the key files
KEY="$(ssh-keygen -lf keys/key.pub | cut -d " " -f 2)"
KEY2="$(ssh-keygen -lf keys/key2.pub | cut -d " " -f 2)"
echo "KEY=${KEY}"
echo "KEY2=${KEY2}"

# which key gitz encrypts with: the public key file
export GITZ_SSH_KEY="${T}/keys/key.pub"

echo "=========================== step 2"
echo "the remote (a bare repository) and repository a with one commit and three files which"
echo "will become secrets. Expected: a has one commit, the remote is empty."

OUT="$(git init -q --bare -b main remote.git 2>&1 && git init -q -b main a 2>&1 && cd a && git config user.name "gitz example" && git config user.email "gitz@example" && git config commit.gpgsign false && git remote add origin ../remote.git && echo "a project" > README.md && git add README.md && git commit -q -m "first commit" 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: step 2: creating the repositories failed with exit code >${STATUS}<"
  exit 1
fi

printf 'USER=admin\nPASSWORD=hunter2\nHOST=example.com\n' > a/.env
mkdir -p a/secrets
printf 'token-12345\n' > a/secrets/token.txt
head -c 300 /dev/urandom > a/secrets/cert.bin
cp a/secrets/cert.bin cert.bin.original

if [[ "$(git -C a rev-list --count HEAD)" != "1" ]]; then
  echo "${0} error: step 2: repository a should have 1 commit, it has >$(git -C a rev-list --count HEAD)<"
  exit 1
fi

if [[ -n "$(git -C remote.git for-each-ref)" ]]; then
  echo "${0} error: step 2: the remote should be empty, it has >$(git -C remote.git for-each-ref)<"
  exit 1
fi

# ================================================================
# 2. gitz init
# ================================================================

echo "=========================== step 3"
echo "gitz --version. Expected: one line 'gitz <version>'."

OUT="$(gitz --version 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" || "${OUT}" != "gitz "* ]]; then
  echo "${0} error: step 3: expected 'gitz <version>' and exit code 0, got >${OUT}< with exit code >${STATUS}<"
  exit 1
fi

echo "=========================== step 4"
echo "gitz init in a. Expected: gitz.sh created (an empty list), the filter defined in .git/config,"
echo "'* filter=gitz' in .git/info/attributes, four hooks."

OUT="$(cd a && gitz init 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: step 4: gitz init should end with exit code 0, it ended with >${STATUS}<"
  exit 1
fi

if [[ ! -f a/gitz.sh ]] || ! grep -q '^GITZ_LIST=($' a/gitz.sh; then
  echo "${0} error: step 4: a/gitz.sh with a line 'GITZ_LIST=(' was expected"
  exit 1
fi

if [[ "$(git -C a config --local --get filter.gitz.required)" != "true" || "$(git -C a config --local --get filter.gitz.process)" != "gitz filter-process" ]]; then
  echo "${0} error: step 4: filter.gitz.required=true and filter.gitz.process='gitz filter-process' were expected in a/.git/config, found >$(git -C a config --local --get-regexp '^filter\.gitz' | tr '\n' ' ')<"
  exit 1
fi

if ! grep -q '^\* filter=gitz$' a/.git/info/attributes; then
  echo "${0} error: step 4: line '* filter=gitz' was expected in a/.git/info/attributes, it has >$(cat a/.git/info/attributes)<"
  exit 1
fi

if [[ ! -x a/.git/hooks/pre-commit || ! -x a/.git/hooks/pre-push || ! -x a/.git/hooks/post-checkout || ! -x a/.git/hooks/post-merge ]]; then
  echo "${0} error: step 4: hooks pre-commit, pre-push, post-checkout, post-merge were expected in a/.git/hooks, found >$(ls a/.git/hooks | grep -v sample | tr '\n' ' ')<"
  exit 1
fi

# ================================================================
# 3. The key: what happens without it, then ssh-add
# ================================================================

echo "=========================== step 5"
echo "gitz add while the key is NOT loaded in the ssh-agent. Expected: it fails, says which"
echo "ssh-add to run, and the list stays empty."

OUT="$(cd a && gitz add .env 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" == "0" ]]; then
  echo "${0} error: step 5: gitz add should fail without the key in the ssh-agent, it ended with exit code 0"
  exit 1
fi

if [[ "${OUT}" != *"has to be loaded in the ssh-agent"* || "${OUT}" != *"ssh-add \"${T}/keys/key\""* ]]; then
  echo "${0} error: step 5: the message should say that the key has to be loaded and give 'ssh-add \"${T}/keys/key\"', got >${OUT}<"
  exit 1
fi

if grep -q '\.env' a/gitz.sh; then
  echo "${0} error: step 5: .env must not be on the list after a failed gitz add, gitz.sh is >$(cat a/gitz.sh)<"
  exit 1
fi

echo "=========================== step 6"
echo "ssh-add keys/key. Expected: the agent lists the fingerprint KEY."

OUT="$(ssh-add keys/key 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: step 6: ssh-add keys/key failed with exit code >${STATUS}<: >${OUT}<"
  exit 1
fi

if [[ "$(ssh-add -l 2>&1)" != *"${KEY}"* ]]; then
  echo "${0} error: step 6: the ssh-agent should list KEY=>${KEY}<, ssh-add -l says >$(ssh-add -l 2>&1)<"
  exit 1
fi

# ================================================================
# 4. gitz add, git add, commit
# ================================================================

echo "=========================== step 7"
echo "gitz add .env secrets (a file and a directory). Expected: three lines in the list, one for"
echo "each file. Only gitz.sh is changed: nothing is staged."

OUT="$(cd a && gitz add .env secrets 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: step 7: gitz add should end with exit code 0, it ended with >${STATUS}<"
  exit 1
fi

LIST="$(sed -n '/^GITZ_LIST=(/,/^)/p' a/gitz.sh | grep '"' | tr -d ' ' | tr '\n' ' ')"
if [[ "${LIST}" != '".env" "secrets/cert.bin" "secrets/token.txt" ' ]]; then
  echo "${0} error: step 7: the list should be .env, secrets/cert.bin, secrets/token.txt (files, no directory), it is >${LIST}<"
  exit 1
fi

if [[ "${OUT}" != *"nothing was staged"* ]]; then
  echo "${0} error: step 7: gitz add should say that nothing was staged, it said >${OUT}<"
  exit 1
fi

if [[ -n "$(git -C a diff --cached --name-only)" ]]; then
  echo "${0} error: step 7: gitz add must not stage anything, staged is >$(git -C a diff --cached --name-only | tr '\n' ' ')<"
  exit 1
fi

echo "=========================== step 8"
echo "git add gitz.sh .env secrets: what goes into the commit is your decision. Expected: git"
echo "encrypts the listed files on the way in, gitz.sh is staged plain."

OUT="$(cd a && git add gitz.sh .env secrets 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: step 8: git add should end with exit code 0, it ended with >${STATUS}<, output >${OUT}<"
  exit 1
fi

if [[ "$(git -C a cat-file blob :.env | head -n 1)" != "#ssenc1 lines "* ]]; then
  echo "${0} error: step 8: the staged .env should start with '#ssenc1 lines', it starts with >$(git -C a cat-file blob :.env | head -n 1)<"
  exit 1
fi

if [[ "$(git -C a cat-file blob :secrets/cert.bin | head -n 1)" != "#ssenc1 blob "* ]]; then
  echo "${0} error: step 8: the staged secrets/cert.bin (binary) should start with '#ssenc1 blob', it starts with >$(git -C a cat-file blob :secrets/cert.bin | head -n 1)<"
  exit 1
fi

if [[ "$(git -C a cat-file blob :gitz.sh | head -n 1)" != "#!/bin/bash" ]]; then
  echo "${0} error: step 8: gitz.sh should be staged, plain, it starts with >$(git -C a cat-file blob :gitz.sh | head -n 1)<"
  exit 1
fi

echo "=========================== step 9"
echo "git commit. Expected: the hook says which files are committed encrypted; the working"
echo "directory still has the plain files."

OUT="$(cd a && git commit -m "secrets" 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: step 9: git commit should end with exit code 0, it ended with >${STATUS}<"
  exit 1
fi

if [[ "${OUT}" != *"gitz: committed encrypted: .env, secrets/cert.bin, secrets/token.txt"* ]]; then
  echo "${0} error: step 9: 'gitz: committed encrypted: .env, secrets/cert.bin, secrets/token.txt' was expected in the output, got >${OUT}<"
  exit 1
fi

if [[ "$(sed -n 2p a/.env)" != "PASSWORD=hunter2" ]] || ! cmp -s a/secrets/cert.bin cert.bin.original; then
  echo "${0} error: step 9: the working directory should still have the plain files, line 2 of .env is >$(sed -n 2p a/.env)<"
  exit 1
fi

# ================================================================
# 5. git push: without the key, then with it
# ================================================================

echo "=========================== step 10"
echo "the key is taken out of the ssh-agent, then git push. Expected: the push is stopped by"
echo "gitz with the ssh-add to run, the remote stays empty."

ssh-add -d keys/key.pub > /dev/null 2>&1

OUT="$(cd a && git push -u origin main 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" == "0" ]]; then
  echo "${0} error: step 10: git push should fail without the key in the ssh-agent, it ended with exit code 0"
  exit 1
fi

if [[ "${OUT}" != *"gitz pre-push: the key of gitz doesn't work"* || "${OUT}" != *"ssh-add \"${T}/keys/key\""* || "${OUT}" != *"gitz pre-push: the push is stopped, nothing was sent"* ]]; then
  echo "${0} error: step 10: the message should say that the key doesn't work, give the ssh-add and say that the push is stopped, got >${OUT}<"
  exit 1
fi

if [[ -n "$(git -C remote.git for-each-ref)" ]]; then
  echo "${0} error: step 10: the remote should still be empty, it has >$(git -C remote.git for-each-ref)<"
  exit 1
fi

echo "=========================== step 11"
echo "ssh-add keys/key again, git push. Expected: the push goes through and says which files"
echo "are pushed encrypted."

ssh-add keys/key > /dev/null 2>&1

OUT="$(cd a && git push -u origin main 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: step 11: git push should end with exit code 0, it ended with >${STATUS}<"
  exit 1
fi

if [[ "${OUT}" != *"gitz: pushed encrypted: .env, secrets/cert.bin, secrets/token.txt"* ]]; then
  echo "${0} error: step 11: 'gitz: pushed encrypted: .env, secrets/cert.bin, secrets/token.txt' was expected in the output, got >${OUT}<"
  exit 1
fi

echo "=========================== step 12"
echo "the other end: what the remote stores. Expected: the listed files encrypted for KEY,"
echo "README.md and gitz.sh plain, no plain line of .env."

OUT="$(git -C remote.git cat-file blob main:.env 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" || "$(echo "${OUT}" | head -n 1)" != "#ssenc1 lines "* ]]; then
  echo "${0} error: step 12: .env on the remote should start with '#ssenc1 lines', it starts with >$(echo "${OUT}" | head -n 1)<"
  exit 1
fi

if [[ "${OUT}" == *"PASSWORD"* || "${OUT}" == *"hunter2"* ]]; then
  echo "${0} error: step 12: .env on the remote contains a plain part of the file: >${OUT}<"
  exit 1
fi

if [[ "$(echo "${OUT}" | grep '^#slot ssh ' | cut -d " " -f 4)" != "${KEY}" ]]; then
  echo "${0} error: step 12: .env on the remote should be encrypted for KEY=>${KEY}<, its key line names >$(echo "${OUT}" | grep '^#slot ssh ' | cut -d " " -f 4)<"
  exit 1
fi

if [[ "$(git -C remote.git cat-file blob main:secrets/cert.bin | head -n 1)" != "#ssenc1 blob "* || "$(git -C remote.git cat-file blob main:secrets/token.txt | head -n 1)" != "#ssenc1 lines "* ]]; then
  echo "${0} error: step 12: secrets/cert.bin ('#ssenc1 blob') and secrets/token.txt ('#ssenc1 lines') should be encrypted on the remote"
  exit 1
fi

if [[ "$(git -C remote.git cat-file blob main:README.md)" != "a project" ]]; then
  echo "${0} error: step 12: README.md is not listed, it should be plain on the remote, it is >$(git -C remote.git cat-file blob main:README.md)<"
  exit 1
fi

echo "=========================== step 13"
echo "gitz status. Expected: exit code 0, no FAIL, every stored version encrypted for KEY."

OUT="$(cd a && gitz status 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" || "${OUT}" == *"FAIL"* || "${OUT}" == *"PLAIN"* ]]; then
  echo "${0} error: step 13: gitz status should end with exit code 0 without FAIL and PLAIN, exit code >${STATUS}<"
  exit 1
fi

if [[ "$(echo "${OUT}" | grep -c "remote (origin/main)     encrypted \[${KEY}\]")" != "3" ]]; then
  echo "${0} error: step 13: three lines 'remote (origin/main)     encrypted [${KEY}]' were expected, found >$(echo "${OUT}" | grep -c "remote (origin/main)     encrypted \[${KEY}\]")<"
  exit 1
fi

# ================================================================
# 6. Every day: an edit of one line
# ================================================================

echo "=========================== step 14"
echo "one line of .env is edited. Expected: git diff shows the plain lines."

git -C remote.git cat-file blob main:.env | grep -v '^#' > env.remote.before
printf 'USER=admin\nPASSWORD=correct-horse\nHOST=example.com\n' > a/.env

OUT="$(cd a && git diff 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" || "${OUT}" != *"-PASSWORD=hunter2"* || "${OUT}" != *"+PASSWORD=correct-horse"* ]]; then
  echo "${0} error: step 14: git diff should show '-PASSWORD=hunter2' and '+PASSWORD=correct-horse', got >${OUT}<"
  exit 1
fi

echo "=========================== step 15"
echo "git commit -a, git push. Expected: in the file stored on the remote exactly one line"
echo "changed, the other two are byte for byte the same."

OUT="$(cd a && git commit -a -m "new password" 2>&1 && git push 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: step 15: commit and push should end with exit code 0, ended with >${STATUS}<"
  exit 1
fi

git -C remote.git cat-file blob main:.env | grep -v '^#' > env.remote.after

if [[ "$(diff env.remote.before env.remote.after | grep -c '^[<>]')" != "2" ]]; then
  echo "${0} error: step 15: one stored line should have changed (diff: 1 removed + 1 added = 2), diff has >$(diff env.remote.before env.remote.after | grep -c '^[<>]')< such lines"
  exit 1
fi

if [[ "$(sed -n 1p env.remote.before)" != "$(sed -n 1p env.remote.after)" || "$(sed -n 3p env.remote.before)" != "$(sed -n 3p env.remote.after)" ]]; then
  echo "${0} error: step 15: stored lines 1 and 3 should be the same as before the edit"
  exit 1
fi

# ================================================================
# 7. A second clone
# ================================================================

echo "=========================== step 16"
echo "git clone remote.git b. Expected: before 'gitz init' the listed files are encrypted in"
echo "the working directory of b, and gitz status says: gitz init (exit code 1)."

OUT="$(git clone -q remote.git b 2>&1 && cd b && git config user.name "gitz example" && git config user.email "gitz@example" && git config commit.gpgsign false && gitz status 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "1" || "${OUT}" != *"FAIL filters: not set up in this clone"* || "${OUT}" != *"ENCRYPTED, not decrypted here  ->  gitz init"* ]]; then
  echo "${0} error: step 16: gitz status in the fresh clone should end with exit code 1 and point to gitz init, exit code >${STATUS}<"
  exit 1
fi

if [[ "$(head -n 1 b/.env)" != "#ssenc1 lines "* ]]; then
  echo "${0} error: step 16: b/.env should be encrypted before gitz init, it starts with >$(head -n 1 b/.env)<"
  exit 1
fi

echo "=========================== step 17"
echo "gitz init in b. Expected: the listed files are decrypted, identical with those of a,"
echo "git status is clean."

OUT="$(cd b && gitz init 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" || "${OUT}" != *"decrypted: .env, secrets/cert.bin, secrets/token.txt"* ]]; then
  echo "${0} error: step 17: gitz init should end with exit code 0 and say 'decrypted: .env, secrets/cert.bin, secrets/token.txt', exit code >${STATUS}<"
  exit 1
fi

if ! cmp -s a/.env b/.env || ! cmp -s b/secrets/cert.bin cert.bin.original || ! cmp -s a/secrets/token.txt b/secrets/token.txt; then
  echo "${0} error: step 17: the files of b should be identical with the plain files of a"
  exit 1
fi

if [[ -n "$(git -C b status --short)" ]]; then
  echo "${0} error: step 17: git status in b should be clean, it says >$(git -C b status --short)<"
  exit 1
fi

echo "=========================== step 18"
echo "an edit in b: commit, push; then git pull in a. Expected: a gets the plain line, and the"
echo "pull says what was decrypted."

printf 'USER=admin\nPASSWORD=correct-horse\nHOST=example.com\nPORT=5432\n' > b/.env

OUT="$(cd b && git commit -a -m "port" 2>&1 && git push 2>&1 && cd ../a && git pull 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" || "${OUT}" != *"gitz: decrypted: .env"* ]]; then
  echo "${0} error: step 18: commit, push and pull should end with exit code 0 and the pull should say 'gitz: decrypted: .env', exit code >${STATUS}<"
  exit 1
fi

if [[ "$(sed -n 4p a/.env)" != "PORT=5432" ]]; then
  echo "${0} error: step 18: line 4 of a/.env should be 'PORT=5432', it is >$(sed -n 4p a/.env)<"
  exit 1
fi

if [[ "$(git -C remote.git cat-file blob main:.env | grep -c 'PORT')" != "0" ]]; then
  echo "${0} error: step 18: the remote must not have the plain line PORT"
  exit 1
fi

# ================================================================
# 8. The guards
# ================================================================

echo "=========================== step 19"
echo "the line of secrets/token.txt is deleted from gitz.sh by hand and the file is edited."
echo "Expected: git add refuses to store it plain, the staged version stays encrypted."

cp a/gitz.sh gitz.sh.backup
grep -v 'secrets/token.txt' gitz.sh.backup > a/gitz.sh
printf 'token-67890\n' > a/secrets/token.txt

OUT="$(cd a && git add secrets/token.txt 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" == "0" || "${OUT}" != *"is stored encrypted, but it is not on the list of gitz.sh: refusing to store it plain"* ]]; then
  echo "${0} error: step 19: git add should fail with 'refusing to store it plain', exit code >${STATUS}<, output >${OUT}<"
  exit 1
fi

if [[ "$(git -C a cat-file blob :secrets/token.txt | head -n 1)" != "#ssenc1 lines "* ]]; then
  echo "${0} error: step 19: the staged secrets/token.txt should still be encrypted"
  exit 1
fi

# back to the list as it was
cp gitz.sh.backup a/gitz.sh

echo "=========================== step 20"
echo "with the line back: git add, commit, push. Expected: it works, encrypted."

OUT="$(cd a && git add secrets/token.txt 2>&1 && git commit -m "new token" 2>&1 && git push 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" || "$(git -C remote.git cat-file blob main:secrets/token.txt | head -n 1)" != "#ssenc1 lines "* ]]; then
  echo "${0} error: step 20: add, commit and push should end with exit code 0 and the remote should have the token encrypted, exit code >${STATUS}<"
  exit 1
fi

echo "=========================== step 21"
echo "a plain version of .env is staged around the filter (git update-index), then git commit."
echo "Expected: the pre-commit hook of gitz stops the commit."

BEFORE="$(git -C a rev-parse HEAD)"

OUT="$(cd a && git update-index --cacheinfo "100644,$(printf 'PASSWORD=plain\n' | git hash-object -w --stdin),.env" && git commit -m "plain" 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" == "0" || "${OUT}" != *"gitz pre-commit: this commit: >.env< is on the list of gitz.sh but it is stored PLAIN"* || "${OUT}" != *"gitz pre-commit: the commit is stopped"* ]]; then
  echo "${0} error: step 21: git commit should be stopped by gitz pre-commit, exit code >${STATUS}<, output >${OUT}<"
  exit 1
fi

if [[ "$(git -C a rev-parse HEAD)" != "${BEFORE}" ]]; then
  echo "${0} error: step 21: no commit should have been made"
  exit 1
fi

echo "=========================== step 22"
echo "the repair: git add --renormalize .env (through the filter again). Expected: staged"
echo "encrypted, nothing left to commit, gitz verify says ok."

OUT="$(cd a && git add --renormalize -- .env 2>&1 && git status --short 2>&1 && gitz verify 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" || "${OUT}" != "gitz verify: ok, 1 commit(s) checked, no listed file is stored plain"* ]]; then
  echo "${0} error: step 22: after the repair git status should print nothing and gitz verify should say ok, exit code >${STATUS}<, output >${OUT}<"
  exit 1
fi

if [[ "$(git -C a cat-file blob :.env | head -n 1)" != "#ssenc1 lines "* ]]; then
  echo "${0} error: step 22: the staged .env should be encrypted again"
  exit 1
fi

# ================================================================
# 9. Rekey: another key
# ================================================================

echo "=========================== step 23"
echo "before the rekey: gitz status. Expected: every stored version is for KEY, and the"
echo "ssh-keygen line which status prints at its end gives the same fingerprint."

OUT="$(cd a && gitz status 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: step 23: gitz status should end with exit code 0, it ended with >${STATUS}<"
  exit 1
fi

FOUND="$(echo "${OUT}" | grep 'encrypted \[' | sed 's/.*encrypted \[//; s/\]$//' | sort -u)"
if [[ "${FOUND}" != "${KEY}" ]]; then
  echo "${0} error: step 23: every stored version should be encrypted for KEY=>${KEY}<, gitz status shows >${FOUND}<"
  exit 1
fi

COMMAND_OF_STATUS="$(echo "${OUT}" | tail -n 1)"
if [[ "${COMMAND_OF_STATUS}" != *"ssh-keygen -lf \"${T}/keys/key.pub\" | cut -d \" \" -f 2" ]]; then
  echo "${0} error: step 23: the last line of gitz status should be the ssh-keygen command for keys/key.pub, it is >${COMMAND_OF_STATUS}<"
  exit 1
fi

if [[ "$(eval "${COMMAND_OF_STATUS}")" != "${KEY}" ]]; then
  echo "${0} error: step 23: the command printed by gitz status should print KEY=>${KEY}<, it printed >$(eval "${COMMAND_OF_STATUS}")<"
  exit 1
fi

echo "=========================== step 24"
echo "ssh-add keys/key2, gitz rekey keys/key2.pub. Expected: the staged versions are for KEY2,"
echo "the last commit still for KEY, the working directory untouched."

ssh-add keys/key2 > /dev/null 2>&1

OUT="$(cd a && gitz rekey "${T}/keys/key2.pub" 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" || "${OUT}" != *"old key: ${KEY}"* || "${OUT}" != *"new key: ${KEY2}"* ]]; then
  echo "${0} error: step 24: gitz rekey should end with exit code 0 and name the old key KEY and the new key KEY2, exit code >${STATUS}<"
  exit 1
fi

if [[ "$(git -C a cat-file blob :.env | grep '^#slot ssh ' | cut -d " " -f 4)" != "${KEY2}" || "$(git -C a cat-file blob :secrets/cert.bin | grep '^#slot ssh ' | cut -d " " -f 4)" != "${KEY2}" ]]; then
  echo "${0} error: step 24: the staged .env and secrets/cert.bin should be encrypted for KEY2=>${KEY2}<"
  exit 1
fi

if [[ "$(git -C a cat-file blob HEAD:.env | grep '^#slot ssh ' | cut -d " " -f 4)" != "${KEY}" ]]; then
  echo "${0} error: step 24: the last commit should still have .env encrypted for KEY"
  exit 1
fi

if [[ "$(sed -n 2p a/.env)" != "PASSWORD=correct-horse" ]]; then
  echo "${0} error: step 24: the working directory should be untouched, line 2 of a/.env is >$(sed -n 2p a/.env)<"
  exit 1
fi

echo "=========================== step 25"
echo "git status while GITZ_SSH_KEY still names the old key. Expected: stopped, the message says"
echo "that GITZ_SSH_KEY has to name the new key."

OUT="$(cd a && git status --short 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" == "0" || "${OUT}" != *"the stored version can't be opened with this key"* || "${OUT}" != *"GITZ_SSH_KEY has to name the new key"* ]]; then
  echo "${0} error: step 25: git status should fail and say that GITZ_SSH_KEY has to name the new key, exit code >${STATUS}<, output >${OUT}<"
  exit 1
fi

echo "=========================== step 26"
echo "GITZ_SSH_KEY=keys/key2.pub, git commit, git push. Expected: the remote stores every"
echo "listed file for KEY2."

export GITZ_SSH_KEY="${T}/keys/key2.pub"

OUT="$(cd a && git commit -m "gitz rekey" 2>&1 && git push 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: step 26: commit and push should end with exit code 0, ended with >${STATUS}<"
  exit 1
fi

if [[ "$(git -C remote.git cat-file blob main:.env | grep '^#slot ssh ' | cut -d " " -f 4)" != "${KEY2}" || "$(git -C remote.git cat-file blob main:secrets/token.txt | grep '^#slot ssh ' | cut -d " " -f 4)" != "${KEY2}" || "$(git -C remote.git cat-file blob main:secrets/cert.bin | grep '^#slot ssh ' | cut -d " " -f 4)" != "${KEY2}" ]]; then
  echo "${0} error: step 26: .env, secrets/token.txt and secrets/cert.bin on the remote should be encrypted for KEY2=>${KEY2}<"
  exit 1
fi

echo "=========================== step 27"
echo "after the rekey: gitz status. Expected: every stored version is for KEY2, and the"
echo "ssh-keygen line of status gives KEY2."

OUT="$(cd a && gitz status 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: step 27: gitz status should end with exit code 0, it ended with >${STATUS}<"
  exit 1
fi

FOUND="$(echo "${OUT}" | grep 'encrypted \[' | sed 's/.*encrypted \[//; s/\]$//' | sort -u)"
if [[ "${FOUND}" != "${KEY2}" ]]; then
  echo "${0} error: step 27: every stored version should be encrypted for KEY2=>${KEY2}<, gitz status shows >${FOUND}<"
  exit 1
fi

COMMAND_OF_STATUS="$(echo "${OUT}" | tail -n 1)"
if [[ "$(eval "${COMMAND_OF_STATUS}")" != "${KEY2}" ]]; then
  echo "${0} error: step 27: the command printed by gitz status (>${COMMAND_OF_STATUS}<) should print KEY2=>${KEY2}<, it printed >$(eval "${COMMAND_OF_STATUS}")<"
  exit 1
fi

if [[ "${KEY}" == "${KEY2}" ]]; then
  echo "${0} error: step 27: KEY and KEY2 are the same fingerprint, the two keys were not generated"
  exit 1
fi

echo "=========================== step 28"
echo "the other clone still has the old key in GITZ_SSH_KEY: git pull in b. Expected: stopped,"
echo "the message names the key the files are encrypted for."

OUT="$(cd b && GITZ_SSH_KEY="${T}/keys/key.pub" git pull 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" == "0" || "${OUT}" != *"can't be opened with this key: it is encrypted for [${KEY2}]"* ]]; then
  echo "${0} error: step 28: git pull with the old key should fail with 'can't be opened with this key: it is encrypted for [${KEY2}]', exit code >${STATUS}<, output >${OUT}<"
  exit 1
fi

echo "=========================== step 29"
echo "b with the new key: git reset --hard origin/main (finishes the pull). Expected: plain"
echo "files, the same as in a, git status clean."

OUT="$(cd b && git reset --hard origin/main 2>&1 && git status --short 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" ]] || ! cmp -s a/.env b/.env || ! cmp -s a/secrets/token.txt b/secrets/token.txt || ! cmp -s b/secrets/cert.bin cert.bin.original; then
  echo "${0} error: step 29: after git reset --hard origin/main with the new key the files of b should be the plain files of a, exit code >${STATUS}<"
  exit 1
fi

if [[ -n "$(git -C b status --short)" ]]; then
  echo "${0} error: step 29: git status in b should be clean, it says >$(git -C b status --short)<"
  exit 1
fi

echo "=========================== step 30"
echo "gitz verify for the whole history of the remote, without any key (what CI does)."
echo "Expected: exit code 0, no listed file was ever pushed plain."

OUT="$(cd a && SSH_AUTH_SOCK= GITZ_SSH_KEY= gitz verify "$(git rev-list --max-parents=0 origin/main)..origin/main" 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${STATUS}" != "0" || "${OUT}" != "gitz verify: ok, "* ]]; then
  echo "${0} error: step 30: gitz verify should say ok for every pushed commit, exit code >${STATUS}<, output >${OUT}<"
  exit 1
fi

# ================================================================
# 10. The end: the keys out of the agent
# ================================================================

echo "=========================== step 31"
echo "the two keys of the example are taken out of the ssh-agent. Expected: the agent doesn't"
echo "list them any more."

ssh-add -d keys/key.pub > /dev/null 2>&1
ssh-add -d keys/key2.pub > /dev/null 2>&1

OUT="$(ssh-add -l 2>&1)"
STATUS="${?}"
echo "${OUT}"

if [[ "${OUT}" == *"${KEY}"* || "${OUT}" == *"${KEY2}"* ]]; then
  echo "${0} error: step 31: the keys of the example should be out of the ssh-agent, ssh-add -l says >${OUT}<"
  exit 1
fi

cat <<EEE

    all 31 steps passed

    what was created is left to look at: ${T}
      a, b          the two clones (plain files)
      remote.git    the remote:  git -C "${T}/remote.git" cat-file blob main:.env

EEE
