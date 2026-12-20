#!/bin/bash
# RexCheck pull-based deploy. rexcheck-autodeploy.timer runs this every two
# minutes as root. It needs no key or token: it reads the public repo and the
# public GitHub API.
#
#   1. fetch origin/master in /opt/rexcheck
#   2. if that commit is not the one last deployed, ask GitHub whether the CI
#      workflow passed on it; deploy only on success (never while CI is still
#      running, never after a failure)
#   3. check out the commit, rebuild and restart the stack, wait for the
#      healthchecks, then check /up through Caddy
#
# Logs go to journald: journalctl -u rexcheck-autodeploy -f
# deploy/lightsail/.env is never read for secrets or written: git leaves
# ignored files alone and this script never runs `git clean`. It only reads
# SITE_ADDRESS from it, to send the health check to the right host.
set -euo pipefail

APP_DIR="${REXCHECK_APP_DIR:-/opt/rexcheck}"
BRANCH="${REXCHECK_DEPLOY_BRANCH:-master}"
REPO="${REXCHECK_GITHUB_REPO:-Mizore66/RexCheck}"
WORKFLOW="${REXCHECK_CI_WORKFLOW:-ci.yml}"
STATE_DIR="${REXCHECK_STATE_DIR:-/var/lib/rexcheck}"
WAIT_TIMEOUT="${REXCHECK_WAIT_TIMEOUT:-900}"
LOCK_FILE="${REXCHECK_LOCK_FILE:-/run/rexcheck-autodeploy.lock}"
COMPOSE_DIR="$APP_DIR/deploy/lightsail"

log() { echo "autodeploy: $*"; }

# One run at a time. A build can outlast the two-minute timer.
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  log "another run is still going; skipping"
  exit 0
fi

if [ ! -f "$COMPOSE_DIR/.env" ]; then
  log "no $COMPOSE_DIR/.env yet, so there is no stack to update; skipping"
  exit 0
fi
if [ "$(systemctl is-active rexcheck.service 2>/dev/null || true)" = "activating" ]; then
  log "rexcheck.service is still starting the stack; skipping"
  exit 0
fi

mkdir -p "$STATE_DIR"
deployed="$(cat "$STATE_DIR/deployed" 2>/dev/null || true)"
failed="$(cat "$STATE_DIR/failed" 2>/dev/null || true)"

# Git runs as the checkout's owner (ubuntu), so root never owns repo files.
owner="$(stat -c %U "$APP_DIR")"
as_owner() { runuser -u "$owner" -- "$@"; }

as_owner git -C "$APP_DIR" fetch --quiet origin "$BRANCH"
target="$(as_owner git -C "$APP_DIR" rev-parse "origin/$BRANCH")"
short="${target:0:7}"

if [ "$target" = "$deployed" ]; then
  exit 0
fi
if [ "$target" = "$failed" ]; then
  # Already tried and failed; wait for the next commit rather than rebuild
  # every two minutes. `sudo rm /var/lib/rexcheck/failed` retries it.
  exit 0
fi

# -- CI gate ----------------------------------------------------------------
api="https://api.github.com/repos/$REPO/actions/workflows/$WORKFLOW/runs?head_sha=$target&per_page=20"
body="$(mktemp)"
trap 'rm -f "$body"' EXIT
status="$(curl -sS -o "$body" -w '%{http_code}' --max-time 20 \
  -H 'Accept: application/vnd.github+json' -H 'User-Agent: rexcheck-autodeploy' "$api" || echo 000)"
if [ "$status" != "200" ]; then
  # 403/429 is GitHub's unauthenticated limit (60 an hour per IP); this asks
  # at most 30 times an hour, and only while a new commit is waiting.
  log "$short: GitHub API answered $status; will ask again next run"
  exit 0
fi
verdict="$(jq -r --arg sha "$target" '
  [.workflow_runs[] | select(.head_sha == $sha)] as $runs
  | if ($runs | map(select(.conclusion == "success")) | length) > 0 then "success"
    elif ($runs | map(select(.status != "completed")) | length) > 0 then "pending"
    elif ($runs | length) == 0 then "none"
    else "failed" end' "$body")"

case "$verdict" in
  success) ;;
  pending) log "$short: CI is still running; waiting"; exit 0 ;;
  none) log "$short: no CI run for this commit yet; waiting"; exit 0 ;;
  *) log "$short: CI did not pass; not deploying it"; exit 0 ;;
esac

# -- Deploy -------------------------------------------------------------------
log "deploying $short (was ${deployed:0:7})"
# Switches the checkout to the branch if it was on another one. Tracked files
# are reset; ignored files such as .env stay as they are.
as_owner git -C "$APP_DIR" checkout --quiet --force -B "$BRANCH" "$target"

health_url() {
  local site
  site="$(grep -E '^SITE_ADDRESS=' "$COMPOSE_DIR/.env" | tail -n 1 | cut -d= -f2- | tr -d '"'"'" || true)"
  case "$site" in
    http://*)
      local host="${site#http://}"
      echo "-H Host:${host%%/*} http://127.0.0.1/up" ;;
    "")
      echo "http://127.0.0.1/up" ;;
    *)
      local host="${site#https://}"
      host="${host%%/*}"
      echo "--resolve $host:443:127.0.0.1 https://$host/up" ;;
  esac
}

up() {
  (cd "$COMPOSE_DIR" && docker compose up -d --build --remove-orphans --wait --wait-timeout "$WAIT_TIMEOUT")
}

# Put the last good commit back, so a bad merge does not leave the site down.
roll_back() {
  echo "$target" > "$STATE_DIR/failed"
  (cd "$COMPOSE_DIR" && docker compose ps) || true
  if [ -z "$deployed" ]; then
    log "$short: $1; marked failed, and there is no earlier deploy to go back to"
    exit 1
  fi
  log "$short: $1; marked failed, rolling back to ${deployed:0:7}"
  as_owner git -C "$APP_DIR" checkout --quiet --force -B "$BRANCH" "$deployed"
  if up; then
    log "rolled back to ${deployed:0:7}"
  else
    log "rollback to ${deployed:0:7} did not come up healthy either"
  fi
  exit 1
}

if ! up; then
  roll_back "containers did not come up healthy"
fi

# The containers report healthy; check the whole path through Caddy too.
# shellcheck disable=SC2046
for attempt in $(seq 1 30); do
  code="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 $(health_url) || echo 000)"
  if [ "$code" = "200" ]; then
    echo "$target" > "$STATE_DIR/deployed"
    rm -f "$STATE_DIR/failed"
    docker image prune -f >/dev/null 2>&1 || true
    log "$short deployed; /up answered 200"
    exit 0
  fi
  sleep 5
done

roll_back "/up did not answer 200 (last $code)"
