#!/bin/sh
# Wrangler with this project's Cloudflare account from backend/.env – its values win over
# CLOUDFLARE_API_TOKEN / CLOUDFLARE_ACCOUNT_ID set in the shell (e.g. a token for another project).
set -e
cd "$(dirname "$0")/.."
if [ -f .env ]; then
  set -a
  . ./.env
  set +a
fi
exec npx wrangler "$@"
