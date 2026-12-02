#
# Builds the gitz binary for the machine it is executed on.
#
#   /bin/bash compile.sh           (from any directory)
#
# Result:
#   bin/<arch>/gitz                (arch: arm64 | x64)
#
# The last line it prints is the path of the binary, relative to the root of this project.
#
# What it does:
#
#   1. the encryption library (https://github.com/stopsopa/encrypt) is brought to
#      __linked/encrypt, Cargo.toml uses it right there (ssenc = { path = "__linked/encrypt/rust" }):
#        - no directory, or an empty one: git clone --depth 1
#        - a clone made by this script before: git fetch + git reset --hard + git clean
#          (it is a throwaway copy: whatever was changed in it is gone)
#        - a symlink (e.g. to your own checkout of encrypt): used as it is, never changed
#        - anything else: an error, nothing is removed
#   2. cargo build --release
#   3. the result is copied to bin/<arch>/gitz
#
# Env vars (all optional):
#   GITZ_ENCRYPT_REPO     what is cloned. Default: git@github.com:stopsopa/encrypt.git
#   GITZ_VERSION          the version the binary reports. Default: dev (a "dev" binary refuses
#                         to --update). The release workflow gives the tag
#   GITZ_TARGET           build for this rust target instead of the one of this machine
#                         (CI: aarch64-unknown-linux-gnu). The result is then bin/<target>/gitz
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

# TARGET, ARCH_DIR of this machine
source "${_DIR}/bash/detect_arch.sh"

GREEN=$'\033[32m'
RESET=$'\033[0m'

REPO="${GITZ_ENCRYPT_REPO:-git@github.com:stopsopa/encrypt.git}"
ENCRYPT="${_DIR}/__linked/encrypt"

# --- 1. the encrypt repository, latest commit

if [[ -L "${ENCRYPT}" ]]; then
  echo "${ENCRYPT} is a symlink: used as it is, not updated" >&2
elif [[ -d "${ENCRYPT}/.git" ]]; then
  ORIGIN="$(git -C "${ENCRYPT}" remote get-url origin 2> /dev/null)"
  if [[ "${ORIGIN}" != "${REPO}" ]]; then
    echo "${0} error: directory >${ENCRYPT}< is a clone of >${ORIGIN}<, not of GITZ_ENCRYPT_REPO=>${REPO}<. Remove it and start again" >&2
    exit 1
  fi
  echo "updating ${ENCRYPT} to the latest commit of ${REPO}" >&2
  git -C "${ENCRYPT}" fetch --depth 1 origin HEAD >&2
  STATUS="${?}"
  if [[ "${STATUS}" != "0" ]]; then
    echo "${0} error: git fetch failed in >${ENCRYPT}< with exit code >${STATUS}<" >&2
    exit 1
  fi
  git -C "${ENCRYPT}" reset --hard FETCH_HEAD >&2 && git -C "${ENCRYPT}" clean -f -d -q >&2
  STATUS="${?}"
  if [[ "${STATUS}" != "0" ]]; then
    echo "${0} error: git reset / clean failed in >${ENCRYPT}< with exit code >${STATUS}<" >&2
    exit 1
  fi
elif [[ ! -e "${ENCRYPT}" || -z "$(ls -A "${ENCRYPT}" 2> /dev/null)" ]]; then
  echo "cloning ${REPO} to ${ENCRYPT}" >&2
  mkdir -p "${_DIR}/__linked"
  git clone --depth 1 "${REPO}" "${ENCRYPT}" >&2
  STATUS="${?}"
  if [[ "${STATUS}" != "0" ]]; then
    echo "${0} error: git clone of GITZ_ENCRYPT_REPO=>${REPO}< to >${ENCRYPT}< failed with exit code >${STATUS}<" >&2
    exit 1
  fi
else
  echo "${0} error: >${ENCRYPT}< exists, is not empty and is not a git clone: nothing is removed by this script, remove it yourself" >&2
  exit 1
fi

if [[ ! -f "${ENCRYPT}/rust/Cargo.toml" ]]; then
  echo "${0} error: the library is not where it is expected: file >${ENCRYPT}/rust/Cargo.toml< doesn't exist" >&2
  exit 1
fi

echo "encrypt: $(git -C "${ENCRYPT}" log -1 --format='%h %cd %s' --date=short 2> /dev/null)" >&2

# --- 2. the build

OUT_DIR="${ARCH_DIR}"
if [[ -n "${GITZ_TARGET}" ]]; then
  TARGET="${GITZ_TARGET}"
  OUT_DIR="${GITZ_TARGET}"
fi

# a local build never pretends to be a release ("gitz --update" refuses to replace it)
export GITZ_VERSION="${GITZ_VERSION:-dev}"

echo "Building gitz for target '${TARGET}' (GITZ_VERSION=${GITZ_VERSION})..." >&2

if [[ -n "${TARGET}" ]]; then
  cargo build --release --target "${TARGET}" --manifest-path "${_DIR}/Cargo.toml" >&2
  STATUS="${?}"
else
  cargo build --release --manifest-path "${_DIR}/Cargo.toml" >&2
  STATUS="${?}"
fi

if [[ "${STATUS}" != "0" ]]; then
  echo "${0} error: cargo build failed with exit code >${STATUS}<" >&2
  exit "${STATUS}"
fi

# --- 3. bin/<arch>/gitz

SRC_BIN="${_DIR}/target/${TARGET}/release/gitz"
if [[ ! -f "${SRC_BIN}" ]]; then
  SRC_BIN="${_DIR}/target/release/gitz"
fi

if [[ ! -f "${SRC_BIN}" ]]; then
  echo "${0} error: built binary not found at >${SRC_BIN}<" >&2
  exit 1
fi

BIN="${_DIR}/bin/${OUT_DIR}/gitz"

mkdir -p "${_DIR}/bin/${OUT_DIR}"

# A new file, not the old one overwritten in place: macOS kills (exit code 137) a binary whose
# file was overwritten while a process started from it was still running
rm -f "${BIN}"
cp "${SRC_BIN}" "${BIN}"

echo "${GREEN}Done. Binary:${RESET}" >&2

# relative to the root of the project
echo "${BIN#"${_DIR}/"}"
