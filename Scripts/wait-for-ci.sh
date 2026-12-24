#!/bin/bash
# Waits for CI to finish with a commit on main, and fails unless it passed
# there and skipped nothing. The release build tests only the packages: the
# tests of the app, its service and Scribe Settings and the gate replays run
# in CI, so release.yml publishes only what gets past this.
#
#   Scripts/wait-for-ci.sh <full commit SHA>
#
# It asks GitHub from scratch each time, so after a re-run of CI it sees the
# new attempt. Needs jq, and gh with a token that can read Actions.
# From the environment, in seconds:
#   CI_POLL      between two looks (default: 20)
#   CI_PATIENCE  until CI has a run for the commit (default: 600)
#   CI_TIMEOUT   until that run is done (default: 3600)

set -euo pipefail

SHA="${1:-}"
if [[ $# -ne 1 || ! "${SHA}" =~ ^[0-9a-f]{40}$ ]]; then
  echo "usage: $0 <full commit SHA>" >&2
  exit 2
fi
REPO="${GITHUB_REPOSITORY:-iTvX/scribe}"
RERUN_RELEASE="re-run the failed jobs of this release${GITHUB_RUN_ID:+ (gh run rerun ${GITHUB_RUN_ID} --failed)}"

fail() {
  echo "::error::$*"
  exit 1
}

# CI's newest run for the commit as "id attempt status conclusion url", or
# nothing. A pull request's run tested another commit, its merge into main.
newest_run() {
  gh api "repos/${REPO}/actions/workflows/ci.yml/runs?event=push&branch=main&head_sha=${SHA}&per_page=100" |
    jq -r '(.workflow_runs // []) | max_by(.run_number) // empty |
      "\(.id) \(.run_attempt) \(.status) \(.conclusion) \(.html_url)"'
}

# The jobs that a successful attempt of a run left out, as all but the first
# are when only documentation changed. Fails while any has not ended.
skipped_jobs() {
  gh api "repos/${REPO}/actions/runs/$1/attempts/$2/jobs?per_page=100" |
    jq -r '(.jobs // []) | if length == 0 or any(.conclusion == null) then error("not every job has ended") else . end |
      map(select(.conclusion != "success").name) | join(", ")'
}

limit="${CI_PATIENCE:-600}"
shown=""
while true; do
  if ! run="$(newest_run)"; then
    state="GitHub did not say how CI is doing"
  elif [[ -z "${run}" ]]; then
    state="CI has no run for ${SHA}; only the last commit of a push to main gets one"
  else
    limit="${CI_TIMEOUT:-3600}"
    read -r id attempt status conclusion url <<< "${run}"
    if [[ "${status}" != completed ]]; then
      state="CI is ${status}: ${url}"
    elif [[ "${conclusion}" != success ]]; then
      fail "CI did not pass on ${SHA} (${conclusion}): ${url}. Re-run it (gh run rerun ${id}), then ${RERUN_RELEASE}. If it cannot pass, fix main and tag the fix; see docs/releasing.md."
    elif skipped="$(skipped_jobs "${id}" "${attempt}")"; then
      if [[ -n "${skipped}" ]]; then
        fail "CI did not test ${SHA}, as when only documentation changed. ${url} skipped: ${skipped}. Tag a commit that it tested."
      fi
      echo "CI passed on ${SHA}: ${url}"
      exit 0
    else
      state="GitHub did not say which jobs CI ran: ${url}"
    fi
  fi

  if [[ "${state}" != "${shown}" ]]; then
    echo "${state}"
    shown="${state}"
  fi
  if (( SECONDS >= limit )); then
    fail "${state}. Gave up after $((SECONDS / 60)) minutes; once CI has passed, ${RERUN_RELEASE}."
  fi
  sleep "${CI_POLL:-20}"
done
