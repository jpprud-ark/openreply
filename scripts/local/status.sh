#!/usr/bin/env bash
# Show what scripts/local-up.sh started and whether it is still running.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-openreply-local}"
for name in web worker cron tunnel; do
  pid_file=".local/pids/$name.pid"
  if [[ -f "$pid_file" ]] && kill -0 "$(cat "$pid_file")" 2>/dev/null; then
    printf '  %-7s running (pid %s)\n' "$name" "$(cat "$pid_file")"
  else
    printf '  %-7s stopped\n' "$name"
  fi
done
docker compose -f docker-compose.yml ps --format '  {{.Service}}  {{.State}}  {{.Status}}' 2>/dev/null || true
url="$(cat .local/public-url 2>/dev/null || true)"
if [[ -n "$url" ]]; then
  echo "  public URL: $url"
  curl -s --max-time 10 "$url/api/health" | head -c 400 && echo
fi
