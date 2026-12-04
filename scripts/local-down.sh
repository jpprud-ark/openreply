#!/usr/bin/env bash
# Stop everything scripts/local-up.sh started: web app, DM worker, cron
# scheduler, Cloudflare tunnel, and the Postgres and Redis containers.
#
# Nothing is deleted. The containers are stopped, not removed, and their data
# stays in the Docker volumes; the next `npm run local:up` picks up where this
# left off. To wipe the local database too (irreversible):
#   COMPOSE_PROJECT_NAME=openreply-local docker compose down -v

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PID_DIR="$ROOT/.local/pids"
export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-openreply-local}"

say() { printf '\033[1;34m[local]\033[0m %s\n' "$*"; }

stop_group() {
  local name="$1" pid_file="$PID_DIR/$1.pid"
  [[ -f "$pid_file" ]] || return 0
  local pid; pid="$(cat "$pid_file")"
  if kill -0 "$pid" 2>/dev/null; then
    say "stopping $name (pid $pid)"
    # Each process was started as its own session leader, so the negative pid
    # reaches its children too (npx -> node, next -> its server).
    kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null
    for _ in $(seq 1 20); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.5
    done
    if kill -0 "$pid" 2>/dev/null; then
      say "$name did not stop in 10 s, killing it"
      kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null
    fi
  fi
  rm -f "$pid_file"
}

# Tunnel first, so Meta stops reaching an app that is shutting down; the worker
# before the datastores, so it can finish the job it holds.
for name in tunnel cron web worker; do
  stop_group "$name"
done
# The quick tunnel's address dies with it.
rm -f "$ROOT/.local/public-url"

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  say "stopping Postgres and Redis (data kept)"
  docker compose -f docker-compose.yml stop postgres redis >/dev/null 2>&1 || true
fi

leftover="$(docker compose -f docker-compose.yml ps --status running -q 2>/dev/null || true)"
if [[ -z "$leftover" ]]; then
  say "everything is stopped."
else
  say "some containers are still running: docker compose -p $COMPOSE_PROJECT_NAME ps"
  exit 1
fi
