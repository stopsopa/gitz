#
# Entrypoint of the image "gitz-git": git + gitz with an ssh-agent of its own.
#
# Starts an ssh-agent inside of the container, loads every private key found in
# ${GITZ_KEYS_DIR} (default of the image: /keys) into it and runs the given command.
#
#   docker run --rm -v "${HOME}/.ssh/gitz:/keys/gitz:ro" -v "$(pwd):/work" gitz-git git status
#   docker run --rm -v "${HOME}/.ssh/gitz:/keys/gitz:ro" -v "$(pwd):/work" gitz-git gitz init
#
# HOST_UID and HOST_GID (both or none): the command runs as that user instead of root, so the
# files it creates belong to the user of the host:
#   docker run --rm -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" ...
#
# The agent lives as long as the container: one command, then it is gone with its keys.
#

# "docker run ... gitz-git -- git status" works too
if [[ "${1}" == "--" ]]; then
  shift
fi

# as root and asked for another user: create it (ssh refuses a uid without a name) and start
# this script again as that user
if [[ "$(id -u)" == "0" && -n "${HOST_UID}" && "${HOST_UID}" != "0" ]]; then
  if [[ ! "${HOST_UID}" =~ ^[0-9]+$ || ! "${HOST_GID}" =~ ^[0-9]+$ ]]; then
    echo "${0} error: HOST_UID and HOST_GID have to be numbers, HOST_UID=>${HOST_UID}< HOST_GID=>${HOST_GID}<"
    exit 1
  fi
  if ! { groupadd -o -g "${HOST_GID}" host && useradd -o -u "${HOST_UID}" -g "${HOST_GID}" -m -d /home/host host; } > /dev/null 2>&1; then
    echo "${0} error: can't create the user HOST_UID=>${HOST_UID}< HOST_GID=>${HOST_GID}<"
    exit 1
  fi
  export HOME="/home/host"
  exec setpriv --reuid "${HOST_UID}" --regid "${HOST_GID}" --init-groups /bin/bash "${0}" "${@}"
fi

eval "$(ssh-agent -s)" > /dev/null

# every file of the directory which is not a public key. From stdin: ssh-add then doesn't
# refuse a file because of its owner or its permissions, which are the ones of the host
for FILE in "${GITZ_KEYS_DIR}"/*; do
  if [[ ! -f "${FILE}" || "${FILE}" == *.pub ]]; then
    continue
  fi
  if ! ssh-add -q - < "${FILE}"; then
    echo "${0} error: ssh-add failed for >${FILE}< (not a private key, or a key with a passphrase)"
    exit 1
  fi
done

exec "${@}"
