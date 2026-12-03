#
# Test 009: gitz --update, against releases in a local directory (slow: compiles gitz three times).
#
# usage (pwd doesn't matter, after /bin/bash compile.sh):
#
#   /bin/bash tests/009/test.sh
#
# Ephemeral files (listed in tests/009/.gitignore): tmp/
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

# name of the binary of this platform in a release, the same names as in src/update.rs
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) ASSET="gitz-darwin-arm64" ;;
  Linux-x86_64) ASSET="gitz-linux-x64" ;;
  Linux-aarch64|Linux-arm64) ASSET="gitz-linux-arm64" ;;
  *) fail "there are no released binaries for this platform ($(uname -s)-$(uname -m)), nothing to test" ;;
esac

RELEASES="${WORK}/releases"
INSTALLED="${WORK}/installed/gitz"
mkdir -p "${WORK}/installed"

# build <version>: a gitz which reports that version, printed: the path of the binary
# (cargo needs the real home directory: the toolchain is there)
function build {
  HOME="${REAL_HOME}" GITZ_VERSION="${1}" cargo build --release --quiet \
    --manifest-path "${_ROOT}/Cargo.toml" --target-dir "${WORK}/target" > "${WORK}/build-${1}.log" 2>&1
  if [[ "${?}" != "0" ]]; then
    cat "${WORK}/build-${1}.log"
    fail "cargo build of version >${1}< failed"
  fi
  cp "${WORK}/target/release/gitz" "${WORK}/gitz-${1}"
}

# release <version>: ${RELEASES}/download/<version>/ with the binary and SHA256SUMS.txt
function release {
  mkdir -p "${RELEASES}/download/${1}"
  cp "${WORK}/gitz-${1}" "${RELEASES}/download/${1}/${ASSET}"
  ( cd "${RELEASES}/download/${1}" && shasum -a 256 "${ASSET}" > SHA256SUMS.txt )
}

echo "compiling three versions of gitz (v1.0.0, v1.1.0, v1.2.0) ..."
build v1.0.0
build v1.1.0
build v1.2.0

release v1.0.0
release v1.1.0
release v1.2.0
echo "v1.2.0" > "${RELEASES}/latest"

export GITZ_RELEASES="${RELEASES}"

cp "${WORK}/gitz-v1.0.0" "${INSTALLED}"

COMMAND='"${INSTALLED}" --version'
EXPECTED_STDOUT="gitz v1.0.0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "the installed binary is v1.0.0"

COMMAND='"${INSTALLED}" --update --check && "${INSTALLED}" --version'
EXPECTED_STDOUT="installed: v1.0.0
latest: v1.2.0
to install it: gitz --update
gitz v1.0.0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--update --check: says that there is something newer, changes nothing"

# stdin of a test is /dev/null: no terminal to ask
COMMAND='"${INSTALLED}" --update 2>&1 | has "needs confirmation and there is no terminal, use GITZ_CONFIRM=false"; "${INSTALLED}" --version'
EXPECTED_STDOUT="needs confirmation and there is no terminal, use GITZ_CONFIRM=false
gitz v1.0.0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--update without a terminal and without GITZ_CONFIRM=false: nothing changed"

COMMAND='GITZ_TEST_ANSWER=n "${INSTALLED}" --update | tail -n 1; "${INSTALLED}" --version'
EXPECTED_STDOUT="nothing changed
gitz v1.0.0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--update answered with n: nothing changed"

COMMAND='GITZ_CONFIRM=false "${INSTALLED}" --update && "${INSTALLED}" --version && ls "${WORK}/installed"'
EXPECTED_STDOUT="installed: v1.0.0
latest: v1.2.0
files to replace:
  ${INSTALLED}
downloading SHA256SUMS.txt
downloading ${ASSET}
checksum ok: ${ASSET}
test ok: downloaded binary reports gitz v1.2.0
test ok: installed binary reports gitz v1.2.0
gitz updated: v1.0.0 -> v1.2.0
gitz v1.2.0
gitz"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--update: to the latest release, every step verified, no file left next to the binary"

COMMAND='GITZ_CONFIRM=false "${INSTALLED}" --update'
EXPECTED_STDOUT="installed: v1.2.0
latest: v1.2.0
gitz is up to date"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--update again: up to date"

COMMAND='GITZ_CONFIRM=false "${INSTALLED}" --update v1.1.0 | tail -n 1 && "${INSTALLED}" --version'
EXPECTED_STDOUT="gitz updated: v1.2.0 -> v1.1.0
gitz v1.1.0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "--update <tag>: an older release can be installed"

# ---------- a release which can't be trusted ----------

# the binary of v1.2.0 was replaced after the checksums were written
echo "tampered" >> "${RELEASES}/download/v1.2.0/${ASSET}"

COMMAND='GITZ_CONFIRM=false "${INSTALLED}" --update 2>&1 | has "checksum of downloaded >${ASSET}< doesn'"'"'t match SHA256SUMS.txt, nothing was changed"; "${INSTALLED}" --version; ls "${WORK}/installed"'
EXPECTED_STDOUT="checksum of downloaded >${ASSET}< doesn't match SHA256SUMS.txt, nothing was changed
gitz v1.1.0
gitz"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "wrong checksum: nothing changed, nothing left behind"

# the checksum is right, but the file is not a gitz of that version (here: v1.0.0 under the name of v1.2.0)
cp "${WORK}/gitz-v1.0.0" "${RELEASES}/download/v1.2.0/${ASSET}"
( cd "${RELEASES}/download/v1.2.0" && shasum -a 256 "${ASSET}" > SHA256SUMS.txt )

COMMAND='GITZ_CONFIRM=false "${INSTALLED}" --update 2>&1 | has "downloaded binary doesn'"'"'t work here, nothing was changed" "should print >gitz v1.2.0<, it printed >gitz v1.0.0<"; "${INSTALLED}" --version'
EXPECTED_STDOUT="downloaded binary doesn't work here, nothing was changed
should print >gitz v1.2.0<, it printed >gitz v1.0.0<
gitz v1.1.0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a binary which reports another version: nothing changed"

COMMAND='GITZ_CONFIRM=false "${INSTALLED}" --update v9.9.9 2>&1 | has "is >v9.9.9< a published release with all files?"; "${INSTALLED}" --update one two 2>&1 | head -n 1; "${INSTALLED}" --version'
EXPECTED_STDOUT="is >v9.9.9< a published release with all files?
gitz error: usage:
gitz v1.1.0"
EXPECTED_STDERR=""
EXPECTED_CODE="0"
test "a release which doesn't exist, wrong arguments"

# a local build is not a release
COMMAND='gitz --update 2>&1'
EXPECTED_STDOUT="gitz error: this binary is a local build (version dev), not a release: there is nothing to compare it with, it can't update itself"
EXPECTED_STDERR=""
EXPECTED_CODE="1"
test "a dev build refuses to update"
