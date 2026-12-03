#
# An example of a command for GITZ_EVENT_ADD (https://github.com/stopsopa/gitz#gitz_event_add):
# every file which "gitz add" just put on its list is also written to the ignore files of
# other tools (.prettierignore, .npmignore, ...), so that a formatter doesn't reformat a
# secret, a package doesn't ship it, and so on.
#
# gitz runs it by itself, after "gitz add <file or directory>..." really added something,
# when this is defined (in ~/.zshrc / ~/.bashrc, or in .git/.env of one repository):
#
#   export GITZ_EVENT_ADD="/bin/bash /path/to/GITZ_EVENT_ADD.sh"
#
# What it gets from gitz:
#   stdin        the paths of the added files, one in each line, relative to the root of the
#                repository, without "./" at the beginning: the form an ignore file wants
#   pwd          the directory "gitz add" was run in. The files of IGNORE_FILES are looked
#                for from there, as they are written. So run "gitz add" in the root of the
#                repository (where the ignore files are), or put a "cd" at the top of this
#                script (gitz gives the root of the repository in GITZ_ROOT)
#
# By hand, to try it (in the root of a repository):
#
#   printf 'secrets/token.txt\n.env\n' | /bin/bash shell/GITZ_EVENT_ADD.sh
#
# What it does:
#
#   1. every file of IGNORE_FILES (below) is looked for: one line for each says whether it
#      was found. A file which is not there is skipped, it is never created.
#   2. then for every path from stdin, for every file which was found: when the file doesn't
#      have a line which is exactly that path, the path is added and a line is printed:
#
#        .prettierignore ADD secrets/token.txt
#
#      A path which is already there: nothing is changed, nothing is printed.
#
# Where a path is added in a file: between the two lines "# gitz" when the file has them,
#
#   node_modules
#   # gitz
#   .env                 <- kept
#   secrets/token.txt    <- added here, at the end of the section
#   # gitz
#   dist
#
# and at the end of the file when it has no such line. Exactly two "# gitz" lines or none:
# a file with one, or with three and more, stops the script with exit code 1 before anything
# is changed in any file.
#
# The exit code of this script is the exit code of "gitz add": 0, or 1 after an error.
#
# Written for bash 3.2 (the one of macOS) and newer. The loops read with "read" from a
# redirect, never from a pipe: no subshell, the paths are handled one by one as they arrive.
#

# The ignore files to keep in step with the list of gitz, as paths from the directory this
# script is run in. All of them use the format of .gitignore.
IGNORE_FILES=(
  ".prettierignore"
  ".npmignore"
  ".dockerignore"
  ".eslintignore"
)

# the line which opens and closes the section of gitz in an ignore file
MARK="# gitz"

# the files of IGNORE_FILES which exist
FOUND_PATHS=()
# for each of them: 2 when it has the two "# gitz" lines, 0 when it has none
FOUND_MARKS=()

# ---------- 1. which ignore files are there, and are their "# gitz" lines right

for FILE in "${IGNORE_FILES[@]}"; do

  if [[ ! -f "${FILE}" ]]; then
    echo "${FILE} not found, skipped"
    continue
  fi

  MARKS="0"
  # "|| [[ -n ... ]]": the last line also when the file doesn't end with a new line
  while IFS= read -r LINE || [[ -n "${LINE}" ]]; do
    LINE="${LINE%$'\r'}"
    if [[ "${LINE}" == "${MARK}" ]]; then
      MARKS="$((MARKS + 1))"
    fi
  done < "${FILE}"

  if [[ "${MARKS}" != "0" && "${MARKS}" != "2" ]]; then
    echo "${0} error: file >${FILE}< has >${MARKS}< lines >${MARK}<: exactly 2 are allowed (the paths go between them), or none (the paths go to the end of the file). Nothing was changed in any file" >&2
    exit 1
  fi

  if [[ "${MARKS}" == "2" ]]; then
    echo "${FILE} found, paths go between the two lines '${MARK}'"
  else
    echo "${FILE} found, no '${MARK}' section: paths go to the end of the file"
  fi

  FOUND_PATHS+=("${FILE}")
  FOUND_MARKS+=("${MARKS}")
done

if [[ "${#FOUND_PATHS[@]}" == "0" ]]; then
  echo "none of the ${#IGNORE_FILES[@]} ignore files exists in >${PWD}<, nothing to do"
  exit 0
fi

# ---------- 2. every path from stdin, into every file which was found

while IFS= read -r ADDED || [[ -n "${ADDED}" ]]; do

  # gitz never sends it, a call by hand may: an ignore file wants the path without "./"
  ADDED="${ADDED#./}"

  if [[ -z "${ADDED}" ]]; then
    continue
  fi

  I="0"
  while [[ "${I}" -lt "${#FOUND_PATHS[@]}" ]]; do

    FILE="${FOUND_PATHS[${I}]}"
    MARKS="${FOUND_MARKS[${I}]}"
    I="$((I + 1))"

    # is the path already in the file (anywhere, also outside of the section), and does the
    # file end with a new line
    EXISTS="0"
    ENDS_WITH_NEW_LINE="1"
    # (after the last line without a new line "read" fails with LINE not empty: one more turn)
    while IFS= read -r LINE || { [[ -n "${LINE}" ]] && ENDS_WITH_NEW_LINE="0"; }; do
      LINE="${LINE%$'\r'}"
      if [[ "${LINE}" == "${ADDED}" ]]; then
        EXISTS="1"
      fi
    done < "${FILE}"

    if [[ "${EXISTS}" == "1" ]]; then
      continue
    fi

    if [[ "${MARKS}" == "2" ]]; then

      # the file is written again to a new file, the path goes in front of the second mark
      SEEN="0"
      while IFS= read -r LINE || [[ -n "${LINE}" ]]; do
        if [[ "${LINE%$'\r'}" == "${MARK}" ]]; then
          SEEN="$((SEEN + 1))"
          if [[ "${SEEN}" == "2" ]]; then
            printf '%s\n' "${ADDED}"
          fi
        fi
        printf '%s\n' "${LINE}"
      done < "${FILE}" > "${FILE}.gitz-event.tmp"

      if [[ "${?}" != "0" ]] || ! mv "${FILE}.gitz-event.tmp" "${FILE}"; then
        rm -f "${FILE}.gitz-event.tmp"
        echo "${0} error: can't write file >${FILE}< (path >${ADDED}< was not added to it)" >&2
        exit 1
      fi

    else

      # at the end of the file, on a line of its own
      if [[ "${ENDS_WITH_NEW_LINE}" == "0" && -s "${FILE}" ]]; then
        printf '\n' >> "${FILE}"
      fi

      if ! printf '%s\n' "${ADDED}" >> "${FILE}"; then
        echo "${0} error: can't write file >${FILE}< (path >${ADDED}< was not added to it)" >&2
        exit 1
      fi

    fi

    echo "${FILE} ADD ${ADDED}"

  done

done
