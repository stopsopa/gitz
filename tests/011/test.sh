#
# Test 011: GITZ_EVENT_ADD: a command of the user run after gitz add, its output in a frame, its exit code forwarded.
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/011/test.sh
#
# Ephemeral files (listed in tests/011/.gitignore): tmp/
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

mkdir -p "${WORK}/a/secrets" "${WORK}/a/dir with space" "${WORK}/scripts with space"
printf 'A=1\n' > "${WORK}/a/.env"
printf 'one\n' > "${WORK}/a/secrets/one.txt"
printf 'two\n' > "${WORK}/a/secrets/two.txt"
printf 'x\n' > "${WORK}/a/dir with space/f i le.txt"
printf 'later\n' > "${WORK}/a/later.txt"
printf 'last\n' > "${WORK}/a/last.txt"
( cd "${WORK}/a" && gitz init > /dev/null ) || fail "gitz init failed"

# The command of the event. It says what it was given (its arguments, then every line of its
# stdin) and where it runs; the file "exit-code" next to it (when there is one) is the exit
# code it ends with.
cat <<'EEE' > "${WORK}/event.sh"
echo "arguments: ${#}"
for ARG in "${@}"; do
  echo "argument: >${ARG}<"
done
COUNT="0"
while IFS= read -r FILE; do
  COUNT="$((COUNT + 1))"
  echo "path: >${FILE}<"
done
echo "paths on stdin: ${COUNT}"
echo "event: ${GITZ_EVENT}"
echo "in the root of the repository: $([[ "$(pwd -P)" == "$(git rev-parse --show-toplevel)" ]] && echo yes || echo no)"
echo "a line for stderr" >&2
echo "second line for stderr" >&2
if [[ -f "$(dirname "${BASH_SOURCE[0]}")/exit-code" ]]; then
  exit "$(cat "$(dirname "${BASH_SOURCE[0]}")/exit-code")"
fi
EEE
cp "${WORK}/event.sh" "${WORK}/scripts with space/event.sh"

export GITZ_EVENT_ADD="/bin/bash ${WORK}/event.sh"

# ---------- the frame, the arguments ----------

# one file: everything gitz add prints, the frame is the last thing (stderr lines are checked in the next test:
# which of two lines of different streams comes first is not guaranteed)
COMMAND='cd "${WORK}/a" && gitz add .env 2>&1 | grep -v "^stderr: "'
EXPECTED_STDOUT=".git/info/attributes updated (\"* filter=gitz\" and the listed files)
added to gitz.sh: .env
nothing was staged, that is yours to do: git add gitz.sh and the added files (git encrypts a listed file when it is staged)
==== GITZ_EVENT_ADD=\"/bin/bash ${WORK}/event.sh\" === start ===
stdout: arguments: 0
stdout: path: >.env<
stdout: paths on stdin: 1
stdout: event: ADD
stdout: in the root of the repository: yes
==== GITZ_EVENT_ADD=\"/bin/bash ${WORK}/event.sh\" === end ==="
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "one file added: the command runs after the add, its stdout in the frame, the path on its stdin (no arguments)"

# a directory and a path with spaces, from a subdirectory: every added file is one line, relative to the root
COMMAND='cd "${WORK}/a/secrets" && gitz add . "../dir with space/f i le.txt" > "${WORK}/out.txt" 2> "${WORK}/err.txt"; echo "exit code: ${?}"; grep "^stdout: path" "${WORK}/out.txt"; grep "^stderr: " "${WORK}/out.txt"; grep -c "^====" "${WORK}/out.txt"; wc -c < "${WORK}/err.txt" | tr -d " "'
EXPECTED_STDOUT="exit code: 0
stdout: path: >secrets/one.txt<
stdout: path: >secrets/two.txt<
stdout: path: >dir with space/f i le.txt<
stdout: paths on stdin: 3
stderr: a line for stderr
stderr: second line for stderr
2
0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a directory and a path with spaces: one line of stdin for each added file, relative to the root; stderr of the command is in the frame too (on the stdout of gitz)"

# ---------- when it is not run ----------

COMMAND='cd "${WORK}/a" && gitz add .env secrets'
EXPECTED_STDOUT="already on the list: .env
already on the list: secrets/one.txt
already on the list: secrets/two.txt
nothing to add"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "nothing new was added (gitz.sh is not changed): the command is not run"

cp "${WORK}/a/gitz.sh" "${WORK}/gitz.sh.before"

COMMAND='cd "${WORK}/a" && gitz add no-such-file 2>&1; cmp gitz.sh "${WORK}/gitz.sh.before" && echo "gitz.sh not changed"'
EXPECTED_STDOUT="gitz error: >no-such-file< is not an existing file or directory
gitz.sh not changed"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz add failed (gitz.sh is not changed): the command is not run"

# the add gets as far as writing the list, then staging fails (the key is gone from the agent):
# the list is put back, so nothing was added and the command is not run
printf 'r\n' > "${WORK}/a/rolled-back.txt"
key_unload 1

COMMAND='cd "${WORK}/a" && gitz add rolled-back.txt 2>&1 | has "has to be loaded in the ssh-agent" "GITZ_EVENT_ADD"; cmp gitz.sh "${WORK}/gitz.sh.before" && echo "gitz.sh not changed"'
EXPECTED_STDOUT="has to be loaded in the ssh-agent
gitz.sh not changed"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "gitz add which can't finish: gitz.sh is as it was, the command is not run"

key_load 1
rm "${WORK}/a/rolled-back.txt"

# only the files which were added by this call, not the ones which were listed before
COMMAND='cd "${WORK}/a" && gitz add .env later.txt | grep -E "^already|^stdout: path"'
EXPECTED_STDOUT="already on the list: .env
stdout: path: >later.txt<
stdout: paths on stdin: 1"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a listed file and a new one: only the new one is on stdin"

# ---------- the exit code ----------

echo "7" > "${WORK}/exit-code"

COMMAND='cd "${WORK}/a" && gitz add last.txt > "${WORK}/out.txt" 2> "${WORK}/err.txt"; echo "exit code: ${?}"; grep -c "^==== .* end ===$" "${WORK}/out.txt"; cat "${WORK}/err.txt"; grep -c "last.txt" gitz.sh; git add gitz.sh last.txt && kind a :last.txt'
EXPECTED_STDOUT="exit code: 7
1
gitz: the command of GITZ_EVENT_ADD ended with exit code 7: that is the exit code of gitz add (the files stay added to gitz.sh)
1
lines"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the command ends with 7: gitz add ends with 7, and says so; the file stays on the list (git add then encrypts it)"

rm "${WORK}/exit-code"
( cd "${WORK}/a" && git add -A && git commit -q -m "secrets" 2> /dev/null ) || fail "git commit failed"

# ---------- the value is a command line ----------

printf 'q\n' > "${WORK}/a/quoted.txt"

# quotes in the value work like in a shell; the arguments of the command are only the ones written in the value
COMMAND='cd "${WORK}/a" && GITZ_EVENT_ADD="/bin/bash \"${WORK}/scripts with space/event.sh\" --fixed \"two words\"" gitz add quoted.txt | grep -E "^====|^stdout: (arg|path)"'
EXPECTED_STDOUT="==== GITZ_EVENT_ADD=\"/bin/bash \"${WORK}/scripts with space/event.sh\" --fixed \"two words\"\" === start ===
stdout: arguments: 2
stdout: argument: >--fixed<
stdout: argument: >two words<
stdout: path: >quoted.txt<
stdout: paths on stdin: 1
==== GITZ_EVENT_ADD=\"/bin/bash \"${WORK}/scripts with space/event.sh\" --fixed \"two words\"\" === end ==="
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the value is a command line: quotes for a path with spaces, own arguments; the paths still come on stdin"

printf 'n\n' > "${WORK}/a/notfound.txt"

COMMAND='cd "${WORK}/a" && GITZ_EVENT_ADD="/no/such/program" gitz add notfound.txt > "${WORK}/out.txt" 2>&1; echo "exit code: ${?}"; grep -E "^====|exit code" "${WORK}/out.txt"; grep -c "^stderr: .*/no/such/program" "${WORK}/out.txt"; git add gitz.sh notfound.txt && kind a :notfound.txt'
EXPECTED_STDOUT="exit code: 127
==== GITZ_EVENT_ADD=\"/no/such/program\" === start ===
==== GITZ_EVENT_ADD=\"/no/such/program\" === end ===
gitz: the command of GITZ_EVENT_ADD ended with exit code 127: that is the exit code of gitz add (the files stay added to gitz.sh)
1
lines"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a command which doesn't exist: exit code 127 of the shell, its message in the frame, the file stays on the list"

printf 'u\n' > "${WORK}/a/undefined.txt"

COMMAND='cd "${WORK}/a" && GITZ_EVENT_ADD= gitz add undefined.txt | grep -c "GITZ_EVENT_ADD"'
EXPECTED_STDOUT="0"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "GITZ_EVENT_ADD not defined: no frame, nothing is run"

# ---------- many files: no limit of the size of arguments ----------

# 3000 files with long names: about 400 KB of paths. A command which doesn't read stdin at all is fine too
mkdir -p "${WORK}/a/many"
for I in $(seq 1 3000); do
  echo "x" > "${WORK}/a/many/a-file-with-a-long-name-which-makes-the-list-of-paths-big-and-bigger-and-bigger-and-even-more-than-that-${I}.txt"
done

COMMAND='cd "${WORK}/a" && GITZ_EVENT_ADD="wc -l" gitz add many | grep -A 1 "=== start ===" | tail -n 1 | tr -s " "; echo "x" > single.txt && GITZ_EVENT_ADD="echo not reading stdin" gitz add single.txt | grep "^stdout: "; echo "exit code: ${PIPESTATUS[0]}"'
EXPECTED_STDOUT="stdout: 3000
stdout: not reading stdin
exit code: 0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "3000 added files arrive as 3000 lines on stdin; a command which doesn't read its stdin works too"
