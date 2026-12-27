#!/bin/bash
#
# gitz - https://github.com/stopsopa/gitz
#
# Files of this repository which are stored ENCRYPTED in git (in .git and on the remote).
# In the working directory they stay plain.
#
#   gitz add <file or directory>...     add to this list (a directory: every file below it)
#   gitz remove <file>...               take off this list
#   gitz status                         what is stored encrypted, and with which key
# The list can also be edited by hand:
#   - one file in each line, in double quotes, the path relative to the root of the repository
#   - only files, never a directory
#   - no variables: gitz reads this file, it never executes it
#
# Commit this file: every clone uses the same list (once in each clone: gitz init).

GITZ_LIST=(
    "__linked.json"
)

# GITZ_ENV: env files which are committed with only their VALUES encrypted (the names of the
# variables, the comments and the layout stay readable). Pairs "plain file::encrypted file":
#
#   gitz encrypt [<file>...]            plain file -> encrypted file
#   gitz decrypt [<file>...]            encrypted file -> plain file
#   gitz --help                         an example of a pair, and everything else about it
#
#   - the plain file stays on this machine (ignored by git), the encrypted one is committed
#   - which variables are encrypted: those whose name matches the mask, a regular expression
#     which is the value of a variable of that env file, e.g. a line ENCODEMASK="/^SECRET_/"
#   - GITZ_MASK="ENCODEMASK": the name of that variable (optional, ENCODEMASK is the default)
#   - automatic: git commit encrypts a plain file which changed (the encrypted file goes into
#     that commit), git pull / checkout decrypt an encrypted file which changed. The two commands
#     above do the same by hand

GITZ_ENV=(
    ".env::.env.enc"
)
# comment 2
