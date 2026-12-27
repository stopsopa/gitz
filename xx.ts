// github edit  : https://github.com/stopsopa/xx/edit/main/templates/xx.ts

// in order to run any xx command with custom export env var:
// (shopt -s expand_aliases; export ENVFILE=.env.ci; xx "docker up")

// 🚀 -
// ✅ -
// ⚙️  -
// 🗑️  -
// 🛑 -
// to call other xx commands from inside any xx command use:
//    shopt -s expand_aliases && source ~/.bashrc
// after that just do:
//   xx <command_name>
const S = "\\";
const GRAY = "\x1b[38;5;244m",
  BLACK = "\x1b[30m",
  RED = "\x1b[31m",
  GREEN = "\x1b[32m",
  YELLOW = "\x1b[33m",
  BLUE = "\x1b[34m",
  MAGENTA = "\x1b[35m",
  CYAN = "\x1b[36m",
  WHITE = "\x1b[37m",
  BOLD = "\x1b[1m",
  REVERSE = "\x1b[7m",
  RESET = "\x1b[0m";

const enter = `printf '\n${GREEN}Press Enter to continue (any other key exits)...${RESET}\n';old=$(stty -g);stty -icanon -echo
IFS= read -r -n1 k 2>/dev/null||IFS= read -r k;stty "$old"
[ -n "$k" ]&&exit 0;`;

const esc = `printf '\n${GREEN}Press any key to continue (Esc to exit)...${RESET}\n';old=$(stty -g);stty -icanon -echo
IFS= read -r -n1 k 2>/dev/null||IFS= read -r k;stty "$old"
[ "$k" = "$(printf '\\033')" ]&&exit 0;`;

type Command = {
  // required. Shell script, written to xx_generated.sh and executed with /bin/bash
  command: string;
  // default: name of the command. Shown under the menu for the selected row
  description?: string;
  // default: false = run straight away
  // true = ask "Run command?" first (XX_CONFIRM=false skips the question)
  confirm?: boolean;
  // default: false = executed with /bin/bash as a separate process
  // true = sourced in the current shell (cd, export, source venv/bin/activate stay after it ends)
  source?: boolean;
  // default: 0. Lower goes first: negative = top, positive = bottom
  // commands with the same order stay in the order of this file
  order?: number;
};

type Commands = Record<string, Command>;

type Ctx = {
  // arguments given after the name of the command: xx <name> [args]
  args: string[];
  // directory xx was called in
  cwd: string;
  // path of this file
  configPath: string;
};

export default (setup: Commands, ctx: Ctx): Commands => {
  return {
    help: {
      command: `
set -e

cat <<EEE

  🐙 GitHub: $(git ls-remote --get-url origin | awk '{\$1=\$1};1' | tr -d '\\n' | sed -E 's/git@github\\.com:([^/]+)\\/(.+)\\.git/https:\\/\\/github.com\\/\\1\\/\\2/g')

  gitz: selected files of a git repository stay plain in the working directory and are
  stored encrypted in git. A Rust program: src/, tests/, example/, see README.md

  xx compile               build bin/<arch>/gitz (clones the encryption library to __linked/encrypt)
  xx test                  compile + unit tests + tests/NNN/test.sh
  xx example               compile + example/auto.sh: the main paths, 31 steps with checks
                           (uses the ssh-agent of this terminal, see the top of example/auto.sh)
  xx "release notes preview" v1.0.0
                           the install part of the release page for that tag, without releasing

  xx ghrunner start        start the self-hosted GitHub Actions runner of this mac (user ghrunner),
  xx ghrunner stop         stop it, or say whether it runs (status). The job
  xx ghrunner status       "Build aarch64-apple-darwin" waits in the queue until it is started
  xx ghrunner              a menu to choose one of the three

  Release: nothing to run here. Commits on main written as Conventional Commits (feat: / fix:)
  keep the pull request "chore(main): release x.y.z" up to date, merging it is the release.
  See RELEASE.md

EEE
`,
      description: `what is this repository and what can be run here`,
      source: false,
      confirm: false,
    },
    [`compile`]: {
      command: `
set -e

/bin/bash compile.sh
`,
      description: `build the gitz binary for this machine: bin/<arch>/gitz`,
      confirm: false,
    },
    [`test`]: {
      command: `
set -e

/bin/bash compile.sh

/bin/bash tests/test.sh
`,
      description: `compile + cargo test + tests/NNN/test.sh (every test has a private ssh-agent, yours is not touched)`,
      confirm: false,
    },
    [`example`]: {
      command: `
set -e

/bin/bash compile.sh

/bin/bash example/auto.sh
`,
      description: `compile + example/auto.sh: init, add, push, clone, guards, rekey in 31 checked steps. Loads two example keys into the ssh-agent of this terminal and takes them out again`,
      confirm: true,
    },
    [`release notes preview`]: {
      command: `
set -e

TAG="\${1:-v0.0.0}"

/bin/bash compile.sh > /dev/null

# the same shape the release job gives to bash/release_notes.sh: binaries + SHA256SUMS.txt
TMP="\$(mktemp -d)"
cp bin/*/gitz "\${TMP}/gitz-local-build"
(cd "\${TMP}" && shasum -a 256 gitz-* > SHA256SUMS.txt)

/bin/bash bash/release_notes.sh "\${TAG}" stopsopa/gitz "\${TMP}"

rm -rf "\${TMP:?}"
`,
      description: `print the part of the github release page added below the changelog: how to update, download and verify. Optional argument: the tag used in the urls, e.g. xx "release notes preview" v1.0.0`,
      confirm: false,
    },
    [`ghrunner`]: {
      command: `
set -e

/bin/bash scripts/ghrunner.sh "\${@}"
`,
      description: `self-hosted GitHub Actions runner of this mac (builds aarch64-apple-darwin), run as user ghrunner through sudo. Argument: start | stop | status, no argument: a menu to choose one  [scripts/ghrunner.sh]`,
    },
    ...setup,
  };
};
