# Test 015: symbolic links in `gitz add`

git never follows a symbolic link: it stores the link itself (the path it points to), and it
runs no filter on it. So gitz has nothing to encrypt in a link, and what is behind a link is
in git only under its real path. `gitz add` therefore **never follows a link and never puts
one on the list, but it always says so**.

A directory `dir_with_links` with one regular file and four links: to a directory of the
repository, to a file of the repository, to a file outside of the repository, to nothing.

- `gitz add dir_with_links`: the file is added; every link gets a line
  `skipped, a symbolic link (-> <target>): <path>` with the reason, and where it leads:
  - inside of the repository: the `gitz add "<real path>"` which would encrypt the target
  - outside of the repository: those files are not in this git
  - nothing which exists
- the list has only the file: no link, nothing of what the links point to
- **a link given by its own name** is skipped the same way: exit code 0, not an error
- the command proposed in the message works: the target is added under its real path
- git commits the links as links (mode `120000`, the content is the path), the commit goes
  through the hooks, and the warning "new files next to encrypted ones are committed plain"
  is not printed for links: they can't be encrypted
- a directory with nothing but links: `nothing to add`, not an error
