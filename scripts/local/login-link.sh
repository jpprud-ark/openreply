#!/usr/bin/env bash
# Print the most recent sign-in link from the local web log.
#
# Locally, with RESEND_API_KEY empty and LOCAL_MAGIC_LINK_CONSOLE=true, the app
# prints magic links to .local/logs/web.log instead of emailing them. Request a
# link on /login first, then run this and open the link in the same browser.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LOG="$ROOT/.local/logs/web.log"
[[ -f "$LOG" ]] || { echo "no web log yet: start with npm run local:up" >&2; exit 1; }
link="$(grep -oE 'https?://[^ ]+/api/auth/callback/[a-z]+\?[^ ]+' "$LOG" | tail -1 || true)"
if [[ -z "$link" ]]; then
  echo "no sign-in link in the log yet: request one on /login first" >&2
  exit 1
fi
echo "$link"
