#!/bin/bash
#
# gitz - https://github.com/stopsopaorg/gitz
#
# Files of this repository which are stored ENCRYPTED in git (in .git and on the remote).
# In the working directory they stay plain.
#
#   gitz add <file or directory>...     add to this list (a directory: every file below it)
#   gitz remove <file>...               take off this list
#   gitz status                         what is stored encrypted, and with which key
#
# The list can also be edited by hand:
#   - one file in each line, in double quotes, the path relative to the root of the repository
#   - only files, never a directory
#   - no variables: gitz reads this file, it never executes it
#
# Commit this file: every clone uses the same list (once in each clone: gitz init).

GITZ_LIST=(
)

# GITZ_ENV: env files stored in git with only their VALUES encrypted (the names of the variables,
# the comments and the layout stay readable). The files themselves, like in GITZ_LIST:
#
#   - committed like any other file (not ignored by git), plain in the working directory
#   - encrypted and decrypted by git itself, the same way as the files of GITZ_LIST: git add
#     encrypts the values, checkout / pull decrypt them. Nothing to run, no second file
#   - which values: those of the variables whose name matches the mask, a regular expression
#     which is the value of a variable of that same file (a line ENCODEMASK="/^SECRET_/"),
#     and every comment line which starts with two hashes
#   - GITZ_MASK="ENCODEMASK": the name of that variable (optional, ENCODEMASK is the default)
#   - a file is on one of the two lists, never on both. More: gitz --help

GITZ_ENV=(
)
