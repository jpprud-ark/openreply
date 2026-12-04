#!/usr/bin/env bash
# Start OpenReply on this machine, with a public HTTPS URL for Meta.
#
#   npm run local:up            production build (next build + next start)
#   npm run local:up -- --dev   next dev instead (hot reload, slower pages)
#
# What it does, in order:
#   1. creates .env from .env.example with fresh secrets (first run only)
#   2. starts Postgres and Redis from docker-compose.yml (data kept in volumes)
#   3. applies the Prisma migrations
#   4. opens the Cloudflare tunnel and writes its URL into NEXTAUTH_URL
#   5. builds (only when the code changed) and starts the web app
#   6. starts the DM worker and the cron scheduler (token refresh)
#   7. waits for /api/health and prints the URLs to paste into Meta
#
# Logs go to .local/logs/, pids to .local/pids/. Stop everything with
# `npm run local:down`; nothing is deleted.
#
# The quick tunnel (LOCAL_TUNNEL=quick, the default) gets a NEW random
# https://*.trycloudflare.com address every time it starts. NEXTAUTH_URL is
# updated automatically, but the webhook callback and OAuth redirect saved in
# the Meta app must be updated by hand after each start. For a fixed address
# use a named tunnel: see docs/aoracaodemulheres.md.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

LOCAL_DIR="$ROOT/.local"
LOG_DIR="$LOCAL_DIR/logs"
PID_DIR="$LOCAL_DIR/pids"
mkdir -p "$LOG_DIR" "$PID_DIR"

MODE="prod"
for arg in "$@"; do
  case "$arg" in
    --dev) MODE="dev" ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-openreply-local}"

say() { printf '\033[1;34m[local]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[local]\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31m[local]\033[0m %s\n' "$*" >&2; exit 1; }

env_get() { node scripts/local/env.mjs get "$1"; }
env_set() { node scripts/local/env.mjs set "$1" "$2"; }

is_running() {
  local pid_file="$PID_DIR/$1.pid"
  [[ -f "$pid_file" ]] && kill -0 "$(cat "$pid_file")" 2>/dev/null
}

# Start a command in its own session so `local-down` can stop it and all of
# its children with one signal to the process group.
start_bg() {
  local name="$1"; shift
  : > "$LOG_DIR/$name.log"
  setsid nohup "$@" >> "$LOG_DIR/$name.log" 2>&1 < /dev/null &
  echo $! > "$PID_DIR/$name.pid"
}

find_cloudflared() {
  if command -v cloudflared >/dev/null 2>&1; then command -v cloudflared
  elif [[ -x "$HOME/.local/bin/cloudflared" ]]; then echo "$HOME/.local/bin/cloudflared"
  else return 1
  fi
}

wait_for() {
  # wait_for <description> <seconds> <command...>
  local what="$1" seconds="$2"; shift 2
  local i
  for ((i = 0; i < seconds; i++)); do
    if "$@" >/dev/null 2>&1; then return 0; fi
    sleep 1
  done
  warn "timed out after ${seconds}s waiting for $what"
  return 1
}

# ---------------------------------------------------------------- checks
command -v docker >/dev/null || die "docker not found"
command -v node >/dev/null || die "node not found"
docker info >/dev/null 2>&1 || die "docker daemon is not reachable"

if is_running web || is_running worker || is_running tunnel; then
  warn "OpenReply is already running (pids in .local/pids). Run 'npm run local:down' first."
  exit 1
fi

# ---------------------------------------------------------------- .env
node scripts/local/env.mjs ensure

WEB_PORT="$(env_get WEB_PORT)"; WEB_PORT="${WEB_PORT:-3000}"
TUNNEL_MODE="$(env_get LOCAL_TUNNEL)"; TUNNEL_MODE="${TUNNEL_MODE:-quick}"

if ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${WEB_PORT}\$"; then
  die "port $WEB_PORT is already in use. Set WEB_PORT in .env to a free port."
fi

# ---------------------------------------------------------------- datastores
say "starting Postgres and Redis (docker compose project $COMPOSE_PROJECT_NAME)"
docker compose -f docker-compose.yml up -d --wait postgres redis

# ---------------------------------------------------------------- dependencies
if [[ ! -d node_modules ]]; then
  say "installing dependencies (npm ci)"
  npm ci
fi
say "generating the Prisma client and applying migrations"
npx prisma generate > "$LOG_DIR/prisma.log" 2>&1 || { cat "$LOG_DIR/prisma.log"; die "prisma generate failed"; }
npx prisma migrate deploy >> "$LOG_DIR/prisma.log" 2>&1 || { cat "$LOG_DIR/prisma.log"; die "prisma migrate deploy failed"; }

# ---------------------------------------------------------------- tunnel
PUBLIC_URL=""
case "$TUNNEL_MODE" in
  quick)
    CLOUDFLARED="$(find_cloudflared)" || die "cloudflared not found (expected in PATH or ~/.local/bin)"
    say "opening a Cloudflare quick tunnel to localhost:$WEB_PORT"
    start_bg tunnel "$CLOUDFLARED" tunnel --no-autoupdate --url "http://localhost:$WEB_PORT"
    for _ in $(seq 1 60); do
      PUBLIC_URL="$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' "$LOG_DIR/tunnel.log" | head -1 || true)"
      [[ -n "$PUBLIC_URL" ]] && break
      sleep 1
    done
    [[ -n "$PUBLIC_URL" ]] || die "the quick tunnel did not report a URL; see .local/logs/tunnel.log"
    ;;
  named)
    CLOUDFLARED="$(find_cloudflared)" || die "cloudflared not found (expected in PATH or ~/.local/bin)"
    PUBLIC_URL="$(env_get LOCAL_PUBLIC_URL)"
    TOKEN="$(env_get CLOUDFLARE_TUNNEL_TOKEN)"
    [[ -n "$PUBLIC_URL" && -n "$TOKEN" ]] || die "LOCAL_TUNNEL=named needs LOCAL_PUBLIC_URL and CLOUDFLARE_TUNNEL_TOKEN in .env"
    say "starting the named Cloudflare tunnel for $PUBLIC_URL"
    # The token is passed through the environment, never on the command line,
    # so it does not show up in `ps`.
    TUNNEL_TOKEN="$TOKEN" start_bg tunnel "$CLOUDFLARED" tunnel --no-autoupdate run
    unset TOKEN
    ;;
  none)
    PUBLIC_URL="http://localhost:$WEB_PORT"
    warn "LOCAL_TUNNEL=none: no public URL, Meta cannot reach this instance"
    ;;
  *) die "LOCAL_TUNNEL must be quick, named or none (got '$TUNNEL_MODE')" ;;
esac
PUBLIC_URL="${PUBLIC_URL%/}"
env_set NEXTAUTH_URL "$PUBLIC_URL"
echo "$PUBLIC_URL" > "$LOCAL_DIR/public-url"

# ---------------------------------------------------------------- web
if [[ "$MODE" == "prod" ]]; then
  STAMP="$({ git rev-parse HEAD 2>/dev/null; git diff HEAD 2>/dev/null; git ls-files --others --exclude-standard 2>/dev/null; } | sha1sum | cut -c1-40)"
  if [[ ! -f .next/BUILD_ID || "$(cat "$LOCAL_DIR/build.stamp" 2>/dev/null)" != "$STAMP" ]]; then
    say "building the web app (next build, takes a minute or two; log in .local/logs/build.log)"
    npm run build > "$LOG_DIR/build.log" 2>&1 || { tail -40 "$LOG_DIR/build.log"; die "build failed"; }
    echo "$STAMP" > "$LOCAL_DIR/build.stamp"
  else
    say "code unchanged since the last build, reusing it"
  fi
  say "starting the web app (next start) on port $WEB_PORT"
  start_bg web npx next start -p "$WEB_PORT"
else
  say "starting the web app (next dev) on port $WEB_PORT"
  start_bg web npx next dev -p "$WEB_PORT"
fi

# ---------------------------------------------------------------- worker + cron
say "starting the DM worker"
start_bg worker npx tsx --env-file=.env worker/dm-worker.ts

if command -v wget >/dev/null 2>&1; then
  CRON_SECRET_VALUE="$(env_get CRON_SECRET)"
  CRON_SECRET="$CRON_SECRET_VALUE" CRON_BASE_URL="http://localhost:$WEB_PORT" start_bg cron sh scripts/cron.sh
  unset CRON_SECRET_VALUE
else
  warn "wget not found: the cron scheduler (Instagram token refresh) was not started"
fi

# ---------------------------------------------------------------- health
say "waiting for the web app"
wait_for "the web app on localhost:$WEB_PORT" 120 curl -fsS -o /dev/null "http://localhost:$WEB_PORT/privacy" \
  || { tail -30 "$LOG_DIR/web.log"; die "the web app did not start"; }

health_ok() { curl -fsS --max-time 10 "$1/api/health" | grep -q '"status":"ok"'; }
wait_for "a healthy /api/health on localhost" 60 health_ok "http://localhost:$WEB_PORT" \
  || warn "local /api/health is not ok yet: curl http://localhost:$WEB_PORT/api/health"

if [[ "$TUNNEL_MODE" != "none" ]]; then
  say "waiting for the tunnel to answer (new trycloudflare names can take ~30 s to resolve)"
  wait_for "the public URL" 90 health_ok "$PUBLIC_URL" \
    || warn "the public URL does not answer yet; try again in a minute: curl $PUBLIC_URL/api/health"
fi

# ---------------------------------------------------------------- summary
cat <<EOF

$(printf '\033[1;32m')OpenReply is running.$(printf '\033[0m')

  Public URL:      $PUBLIC_URL
  Dashboard:       $PUBLIC_URL/login
  Health:          $PUBLIC_URL/api/health
  Local:           http://localhost:$WEB_PORT

  Paste into the Meta app:
    Webhook callback URL:   $PUBLIC_URL/api/webhook
    Verify token:           value of WEBHOOK_VERIFY_TOKEN in .env
                            (print it with: npm run local:verify-token)
    OAuth redirect URI:     $PUBLIC_URL/api/instagram/callback
    Privacy policy URL:     $PUBLIC_URL/privacy
    Terms of service URL:   $PUBLIC_URL/terms
    Data deletion URL:      $PUBLIC_URL/data-deletion

  Sign in: request a link at $PUBLIC_URL/login, then run
    npm run local:login-link
  (no email is sent locally while RESEND_API_KEY is empty)

  Logs:  .local/logs/{web,worker,tunnel,cron,build}.log
  Stop:  npm run local:down   (data in Postgres and Redis is kept)
EOF

if [[ "$TUNNEL_MODE" == "quick" ]]; then
  cat <<EOF

  $(printf '\033[1;33m')Quick tunnel:$(printf '\033[0m') this URL is new on every start. Update the webhook
  callback and the OAuth redirect in the Meta app each time, or set up a
  named tunnel (fixed URL); see docs/aoracaodemulheres.md.
EOF
fi
