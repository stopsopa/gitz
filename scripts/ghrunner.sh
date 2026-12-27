#
# The self-hosted GitHub Actions runner of this mac: start, stop, status.
#
# source of this file: https://stopsopa.github.io/scripts/ghrunner.sh
# (skill "github-actions-self-hosted-runner")
#
# Why: GitHub's own macos runners are often not available, so the jobs of a repository which
# need macOS run on the mac of the maintainer (in the workflow: runs-on: [self-hosted, macOS,
# ARM64]). The runner lives in the home of a separate macOS user (ghrunner), so a job can't
# reach the files and the ssh-agent of the user who works here.
# This script is run by that working user: sudo starts and stops the runner as ghrunner
# (sudo asks for YOUR password, not for the one of ghrunner).
#
# A job waits in the queue of GitHub until the runner is started (GitHub cancels it after 24 h).
#
# How to create that user and to set up the runner (once for a repository):
# https://github.com/stopsopa/gitz/blob/main/runner.md
#
# usage (pwd: inside of the repository, "status" asks gh about it), also as: xx ghrunner [action]
#
#   /bin/bash scripts/ghrunner.sh
#       no argument: a menu (bash/prompt/radio.sh, has to be in the project) with status, start
#       and stop, status selected. After the chosen one is done (start and stop are followed by
#       status) the menu is shown again, in a loop, until esc: then exit code 0.
#       Nobody to ask (stdin is not a terminal): status once, no menu
#
#   /bin/bash scripts/ghrunner.sh start
#       run.sh of the runner in the background, its output goes to <runner directory>/runner.log.
#       Prints the end of that log and "runner started". Already running: says so, exit code 0
#
#   /bin/bash scripts/ghrunner.sh stop
#       stops it (a job which is running on it right now is lost). Not running: says so, exit code 0
#
#   /bin/bash scripts/ghrunner.sh status
#       is it running on this mac, what GitHub says about the runners of this repository, and
#       the link to the page of GitHub which lists them (.../settings/actions/runners)
#       (needs gh, logged in)
#
# Env vars (all optional):
#   GHRUNNER_USER     the macOS user the runner belongs to. Default: ghrunner
#   GHRUNNER_DIR      the directory of the runner (where config.sh and run.sh are).
#                     Default: /Users/<GHRUNNER_USER>/actions-runner
#

_SHELL="$(ps -p $$ -o comm=)"; # bash || sh || zsh
_SHELL="$(basename ${_SHELL//-/})"
case ${_SHELL} in
  zsh)
    _DIR="$( cd "$( dirname "${(%):-%x}" )" && pwd -P )"
    ;;
  sh)
    _DIR="$( cd "$( dirname "${0}" )" && pwd -P )"
    ;;
  *)
    _DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd -P )"
    ;;
esac

_ROOT="$(cd "${_DIR}/.." && pwd)"

GREEN=$'\033[32m'
YELLOW=$'\033[33m'
RESET=$'\033[0m'

GHRUNNER_USER="${GHRUNNER_USER:-ghrunner}"
GHRUNNER_DIR="${GHRUNNER_DIR:-/Users/${GHRUNNER_USER}/actions-runner}"
ACTION="${1}"

RADIO="${_ROOT}/bash/prompt/radio.sh"

# exit code 0: the runner program of that user is running
function running {
  pgrep -u "${GHRUNNER_USER}" -f "Runner.Listener" > /dev/null 2>&1
}

# the home of the other user can't be read by this one: through sudo
function log_tail {
  sudo -u "${GHRUNNER_USER}" tail -n 5 "${GHRUNNER_DIR}/runner.log" 2> /dev/null
}

function runner_start {
  local STATUS
  local I

  if running; then
    echo "runner of user >${GHRUNNER_USER}< is already running"
    return 0
  fi

  sudo -u "${GHRUNNER_USER}" -H /bin/bash -c "cd '${GHRUNNER_DIR}' && nohup ./run.sh > runner.log 2>&1 < /dev/null &"
  STATUS="${?}"

  if [[ "${STATUS}" != "0" ]]; then
    echo "${0} error: can't start run.sh as user GHRUNNER_USER=>${GHRUNNER_USER}< in GHRUNNER_DIR=>${GHRUNNER_DIR}<, exit code >${STATUS}<"
    return 1
  fi

  # it needs a few seconds to connect
  for I in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    if log_tail | grep -q "Listening for Jobs"; then
      break
    fi
    sleep 1
  done

  log_tail

  if running; then
    echo "${GREEN}runner started${RESET} (log: ${GHRUNNER_DIR}/runner.log)"
  else
    echo "${0} error: the runner is not running after the start, see the lines of >${GHRUNNER_DIR}/runner.log< above"
    return 1
  fi
}

function runner_stop {
  local I

  if running; then
    # run.sh and run-helper.sh first: they would start the runner program again
    sudo -u "${GHRUNNER_USER}" pkill -u "${GHRUNNER_USER}" -f "run.sh"
    sudo -u "${GHRUNNER_USER}" pkill -u "${GHRUNNER_USER}" -f "run-helper.sh"
    sudo -u "${GHRUNNER_USER}" pkill -INT -u "${GHRUNNER_USER}" -f "Runner.Listener"

    for I in 1 2 3 4 5 6 7 8 9 10; do
      if running; then
        sleep 1
      else
        break
      fi
    done

    if running; then
      echo "${0} error: the runner of user GHRUNNER_USER=>${GHRUNNER_USER}< is still running after 10 seconds"
      return 1
    fi

    echo "${YELLOW}runner stopped${RESET}"
  else
    echo "runner of user >${GHRUNNER_USER}< is not running"
  fi
}

function runner_status {
  if running; then
    echo "${GREEN}running${RESET} on this mac as user >${GHRUNNER_USER}<"
  else
    echo "${YELLOW}not running${RESET} on this mac (start it: /bin/bash scripts/ghrunner.sh start)"
  fi

  echo "GitHub says:"
  gh api "repos/{owner}/{repo}/actions/runners" --jq '.runners[] | "  \(.name)  status=\(.status)  busy=\(.busy)"'

  # the page of GitHub with the runners of this repository
  echo "  $(gh api "repos/{owner}/{repo}" --jq '.html_url')/settings/actions/runners"
}

# one action by its name, exit code of that action
function act {
  case "${1}" in
    start)
      runner_start
      ;;
    stop)
      runner_stop
      ;;
    status)
      runner_status
      ;;
    *)
      echo "${0} error: unknown action >${1}<, use: start | stop | status"
      return 1
      ;;
  esac
}

# an action given as argument: only that one
if [[ -n "${ACTION}" ]]; then
  act "${ACTION}"
  exit "${?}"
fi

# no argument and nobody to ask: the harmless one, once (the menu would return its default forever)
if [[ ! -t 0 ]]; then
  runner_status
  exit "${?}"
fi

if [[ ! -f "${RADIO}" ]]; then
  echo "${0} error: the menu needs file >${RADIO}<, bring it: curl -fsSL --create-dirs -o bash/prompt/radio.sh https://stopsopa.github.io/bash/prompt/radio.sh"
  exit 1
fi

# no argument: the menu in a loop, until esc. status is the first one and the one selected
while true; do
  # esc: radio.sh prints its own "cancelled with esc" to stderr, here it is just the way out
  ACTION="$(/bin/bash "${RADIO}" --list <(cat <<EEE
status: is the runner running on this mac, and what GitHub says
start: start it in the background (sudo asks for your password)
stop: stop it, a job which is running on it right now is lost (sudo asks for your password)
EEE
) --preselected <(echo "status") 2> /dev/null)"
  STATUS="${?}"

  if [[ "${STATUS}" != "0" ]]; then
    exit 0
  fi

  act "${ACTION}"

  # after a change: what is true now
  if [[ "${ACTION}" != "status" ]]; then
    runner_status
  fi
done
