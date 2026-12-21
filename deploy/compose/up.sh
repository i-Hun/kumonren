#!/bin/sh
# Starts Kumoren on this computer. The first run creates secrets in .env.
set -eu
cd "$(dirname "$0")"
secret() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }
if [ ! -f .env ]; then
  (umask 077; printf 'POSTGRES_PASSWORD=%s\nKUMOREN_TOKEN=%s\n' "$(secret)" "$(secret)" > .env)
fi
docker compose up --build --detach --wait hub
echo "Kumoren hub: http://127.0.0.1:4000 (token: KUMOREN_TOKEN in $(pwd)/.env)"
