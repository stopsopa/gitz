#
# Sourced by compile.sh: says for which platform the binary is built.
#
#   source bash/detect_arch.sh
#
# Defines:
#   ARCH_DIR   name of the directory in bin/: arm64 | x64 | <uname -m>
#   TARGET     rust target of this machine, empty when it is not one of the known ones
#

OS="$(uname -s)"
ARCH="$(uname -m)"

case "${OS}" in
  Darwin)
    case "${ARCH}" in
      arm64|aarch64)
        ARCH_DIR="arm64"
        TARGET="aarch64-apple-darwin"
        ;;
      x86_64|amd64)
        ARCH_DIR="x64"
        TARGET="x86_64-apple-darwin"
        ;;
      *)
        ARCH_DIR="${ARCH}"
        TARGET=""
        ;;
    esac
    ;;
  Linux)
    case "${ARCH}" in
      arm64|aarch64)
        ARCH_DIR="arm64"
        TARGET="aarch64-unknown-linux-gnu"
        ;;
      x86_64|amd64)
        ARCH_DIR="x64"
        TARGET="x86_64-unknown-linux-gnu"
        ;;
      *)
        ARCH_DIR="${ARCH}"
        TARGET=""
        ;;
    esac
    ;;
  *)
    ARCH_DIR="${ARCH}"
    TARGET=""
    ;;
esac
