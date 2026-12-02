# Test 009: `gitz --update`

The binary replaces itself with a release. Here the releases are a **local directory**
(`GITZ_RELEASES=tmp/releases`) with the same layout GitHub has: `latest` (a file with the
tag) and `download/<tag>/<binary of the platform>` + `SHA256SUMS.txt`. The test compiles
three versions of gitz (`GITZ_VERSION=v1.0.0`, `v1.1.0`, `v1.2.0`), which is why it is slow.

Checked, in the order of the rules "all or nothing, nothing is trusted before it is verified":

- `--update --check` only reports
- no terminal and no `GITZ_CONFIRM=false`: refused; the answer `n`: nothing changed
- **`--update`**: checksum verified, the downloaded binary started and asked for its
  version, the installed file replaced, the installed binary asked again; no temporary file
  stays next to it
- already the latest: `up to date`
- **`--update <tag>`** installs an older release
- a binary whose **checksum doesn't match**, and a binary with the right checksum which
  **reports another version**: in both cases the installed binary stays as it was
- a release which doesn't exist, wrong arguments
- a local build (`gitz dev`) refuses to update itself
