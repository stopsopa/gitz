#
# An example of a command for GITZ_EVENT_ADD (https://github.com/stopsopaorg/gitz#gitz_event_add):
# the files which "gitz add" just put on its list are also written to the ignore files of
# other tools (.prettierignore, ...), so that e.g. a formatter doesn't reformat a file which
# is stored encrypted. Only the files with the extensions those tools care about.
#
# gitz runs it by itself, after "gitz add <file or directory>..." really added something,
# when this is defined (in ~/.zshrc / ~/.bashrc, or in .git/.env of one repository):
#
#   export GITZ_EVENT_ADD="/bin/bash /path/to/GITZ_EVENT_ADD.sh"
#
# What it gets from gitz:
#   stdin        the paths of the added files, one in each line, relative to the root of the
#                repository, without "./" at the beginning: the form an ignore file wants
#   pwd          the directory "gitz add" was run in. The files of GITZ_IGNORE_FILES are
#                looked for from there, as they are written. So run "gitz add" in the root of
#                the repository (where the ignore files are), or put a "cd" at the top of
#                this script (gitz gives the root of the repository in GITZ_ROOT)
#
# Two variables say what it works with. Each has a default below and can be given from
# outside (exported in the shell, or in front of a call): a list separated with ":"
#
#   GITZ_IGNORE_FILES   the ignore files to write to
#                         export GITZ_IGNORE_FILES=".prettierignore:.eslintignore:tools/.myignore"
#   GITZ_EXTENSIONS     only added files which end with one of these go to the ignore files
#                         export GITZ_EXTENSIONS=".json:.ts:.js:.tsx:.jsx"
#                       defined but empty (GITZ_EXTENSIONS=""): every added file
#
# By hand, to try it (in the root of a repository):
#
#   printf 'config/secret.json\n.env\n' | /bin/bash shell/GITZ_EVENT_ADD.sh
#   printf '.env\n' | GITZ_IGNORE_FILES=".dockerignore" GITZ_EXTENSIONS="" /bin/bash shell/GITZ_EVENT_ADD.sh
#
# What it does:
#
#   1. it prints the two lists it works with, then every file of GITZ_IGNORE_FILES is looked
#      for: one line for each says whether it was found. A file which is not there is
#      skipped, it is never created.
#   2. then for every path from stdin:
#        - its extension is not one of GITZ_EXTENSIONS: one line "SKIP <path> ...", next path
#        - else for every file which was found: when the file doesn't have a line which is
#          exactly that path, the path is added and a line is printed:
#
#            .prettierignore ADD config/secret.json
#
#          A path which is already there: nothing is changed, nothing is printed.
#
# Where a path is added in a file: always between the two lines "# gitz", at the end of the
# paths which are already there:
#
#   node_modules
#   # gitz
#   .env                 <- kept
#   secrets/token.txt    <- added here, at the end of the section
#   # gitz
#   dist
#
# A file which has no "# gitz" line gets the two lines at its end, with the path between them
# (only when there is a path to add: a file which gets nothing is not touched). Exactly two
# "# gitz" lines or none: a file with one, or with three and more, stops the script with exit
# code 1 before anything is changed in any file.
#
# The exit code of this script is the exit code of "gitz add": 0, or 1 after an error.
#
# Written for bash 3.2 (the one of macOS) and newer. The loops read with "read" from a
# redirect, never from a pipe: no subshell, the paths are handled one by one as they arrive.
#

# The ignore files to keep in step with the list of gitz, as paths from the directory this
# script is run in, separated with ":". All of them use the format of .gitignore.
# From outside: export GITZ_IGNORE_FILES="path:path:path"
GITZ_IGNORE_FILES="${GITZ_IGNORE_FILES-.prettierignore}"

# Only files which end with one of these are written to the ignore files, separated with ":".
# From outside: export GITZ_EXTENSIONS=".json:.ts"   (defined and empty: every file)
GITZ_EXTENSIONS="${GITZ_EXTENSIONS-.json:.ts:.js:.tsx:.jsx}"

# the two lists as arrays ("read -a" from a here-string: no subshell). An empty element
# (two ":" next to each other, a ":" at the end) is not an element.
IGNORE_FILES=()
IFS=':' read -r -a SPLIT <<< "${GITZ_IGNORE_FILES}"
for ITEM in "${SPLIT[@]}"; do
  if [[ -n "${ITEM}" ]]; then
    IGNORE_FILES+=("${ITEM}")
  fi
done

EXTENSIONS=()
IFS=':' read -r -a SPLIT <<< "${GITZ_EXTENSIONS}"
for ITEM in "${SPLIT[@]}"; do
  if [[ -n "${ITEM}" ]]; then
    EXTENSIONS+=("${ITEM}")
  fi
done

echo "GITZ_IGNORE_FILES=>${GITZ_IGNORE_FILES}<"
if [[ "${#EXTENSIONS[@]}" == "0" ]]; then
  echo "GITZ_EXTENSIONS=>${GITZ_EXTENSIONS}< (empty: every added file)"
else
  echo "GITZ_EXTENSIONS=>${GITZ_EXTENSIONS}<"
fi

# checked after the value from outside was taken: nowhere to write, so nothing to do
if [[ "${#IGNORE_FILES[@]}" == "0" ]]; then
  echo "GITZ_IGNORE_FILES is empty: there is no ignore file to write to, nothing was done. Give it a list separated with ':', e.g. GITZ_IGNORE_FILES=\".prettierignore:.eslintignore\""
  exit 0
fi

# the line which opens and closes the section of gitz in an ignore file
MARK="# gitz"

# the files of GITZ_IGNORE_FILES which exist
FOUND_PATHS=()
# for each of them: 2 when it has the two "# gitz" lines, 0 when it has none (it becomes 2
# when the section is created with the first path added to that file)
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
    echo "${0} error: file >${FILE}< has >${MARKS}< lines >${MARK}<: exactly 2 are allowed (the paths go between them), or none (the two lines are added at the end of the file, the paths go between them). Nothing was changed in any file" >&2
    exit 1
  fi

  if [[ "${MARKS}" == "2" ]]; then
    echo "${FILE} found, paths go between the two lines '${MARK}'"
  else
    echo "${FILE} found, no '${MARK}' section: the two lines '${MARK}' are added at its end, paths go between them"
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

  # only the extensions of GITZ_EXTENSIONS (no extension listed: every file)
  if [[ "${#EXTENSIONS[@]}" != "0" ]]; then
    WANTED="0"
    for EXTENSION in "${EXTENSIONS[@]}"; do
      if [[ "${ADDED}" == *"${EXTENSION}" ]]; then
        WANTED="1"
        break
      fi
    done
    if [[ "${WANTED}" == "0" ]]; then
      echo "SKIP ${ADDED} (its extension is not in GITZ_EXTENSIONS)"
      continue
    fi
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

      # no section yet: the two marks at the end of the file, each on a line of its own, the
      # path between them
      if [[ "${ENDS_WITH_NEW_LINE}" == "0" && -s "${FILE}" ]]; then
        printf '\n' >> "${FILE}"
      fi

      if ! printf '%s\n%s\n%s\n' "${MARK}" "${ADDED}" "${MARK}" >> "${FILE}"; then
        echo "${0} error: can't write file >${FILE}< (path >${ADDED}< was not added to it)" >&2
        exit 1
      fi

      # from now on the file has its section: the next paths go between the two marks
      FOUND_MARKS[$((I - 1))]="2"

    fi

    echo "${FILE} ADD ${ADDED}"

  done

done
