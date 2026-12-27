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
# The self-hosted GitHub Actions runner of this mac: it does the job "Build aarch64-apple-darwin"
# of .github/workflows/build.yml. It lives in the home of a separate macOS user (ghrunner), so
# a job can't reach the files and the ssh-agent of the user who works here. This command is run
# by that working user: sudo starts and stops the runner as ghrunner (sudo asks for YOUR password).
#
#   xx ghrunner start      run.sh in the background, output in <runner directory>/runner.log
#   xx ghrunner stop       stop it (a job which is running on it is lost)
#   xx ghrunner status     is it running here, the end of its log, and what GitHub says
#
# GHRUNNER_USER (default: ghrunner), GHRUNNER_DIR (default: /Users/<user>/actions-runner)

GHRUNNER_USER="\${GHRUNNER_USER:-ghrunner}"
GHRUNNER_DIR="\${GHRUNNER_DIR:-/Users/\${GHRUNNER_USER}/actions-runner}"
ACTION="\${1}"

# 0: the runner program of that user is running
function running {
  pgrep -u "\${GHRUNNER_USER}" -f "Runner.Listener" > /dev/null 2>&1
}

function log_tail {
  sudo -u "\${GHRUNNER_USER}" tail -n 5 "\${GHRUNNER_DIR}/runner.log" 2> /dev/null
}

case "\${ACTION}" in
  start)
    if running; then
      echo "runner of user >\${GHRUNNER_USER}< is already running"
      exit 0
    fi
    sudo -u "\${GHRUNNER_USER}" -H /bin/bash -c "cd '\${GHRUNNER_DIR}' && nohup ./run.sh > runner.log 2>&1 < /dev/null &"
    STATUS="\${?}"
    if [[ "\${STATUS}" != "0" ]]; then
      echo "\${0} error: can't start run.sh as user GHRUNNER_USER=>\${GHRUNNER_USER}< in GHRUNNER_DIR=>\${GHRUNNER_DIR}<, exit code >\${STATUS}<"
      exit 1
    fi
    # it needs a few seconds to connect
    for I in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
      if log_tail | grep -q "Listening for Jobs"; then
        break
      fi
      sleep 1
    done
    if running; then
      log_tail
      echo "${GREEN}runner started${RESET} (log: \${GHRUNNER_DIR}/runner.log)"
    else
      log_tail
      echo "\${0} error: the runner is not running after the start, see the lines of >\${GHRUNNER_DIR}/runner.log< above"
      exit 1
    fi
    ;;
  stop)
    if running; then
      # run.sh and run-helper.sh first: they would start the runner program again
      sudo -u "\${GHRUNNER_USER}" pkill -u "\${GHRUNNER_USER}" -f "run.sh"
      sudo -u "\${GHRUNNER_USER}" pkill -u "\${GHRUNNER_USER}" -f "run-helper.sh"
      sudo -u "\${GHRUNNER_USER}" pkill -INT -u "\${GHRUNNER_USER}" -f "Runner.Listener"
      for I in 1 2 3 4 5 6 7 8 9 10; do
        if running; then
          sleep 1
        else
          break
        fi
      done
      if running; then
        echo "\${0} error: the runner of user GHRUNNER_USER=>\${GHRUNNER_USER}< is still running after 10 seconds"
        exit 1
      fi
      echo "${YELLOW}runner stopped${RESET}"
    else
      echo "runner of user >\${GHRUNNER_USER}< is not running"
    fi
    ;;
  status)
    if running; then
      echo "${GREEN}running${RESET} on this mac as user >\${GHRUNNER_USER}<"
    else
      echo "${YELLOW}not running${RESET} on this mac (xx ghrunner start)"
    fi
    echo "GitHub says:"
    gh api "repos/{owner}/{repo}/actions/runners" --jq '.runners[] | "  \\(.name)  status=\\(.status)  busy=\\(.busy)"'
    ;;
  *)
    echo "\${0} error: unknown action >\${ACTION}<, use: xx ghrunner start | stop | status"
    exit 1
    ;;
esac
`,
      description: `self-hosted GitHub Actions runner of this mac (builds aarch64-apple-darwin), run as user ghrunner through sudo. Argument: start | stop | status`,
    },
    ...setup,
  };
};
