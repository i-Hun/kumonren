#!/bin/sh
# Starts Kumoren on this computer. The first run creates secrets in .env.
set -eu
cd "$(dirname "$0")"
secret() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }
touch .env
chmod 600 .env
for name in POSTGRES_PASSWORD KUMOREN_TOKEN LAUNCHER_TOKEN SANDBOX_SECRET; do
  grep -q "^$name=" .env || printf '%s=%s\n' "$name" "$(secret)" >> .env
done
docker compose build sandbox
docker compose up --build --detach --wait hub launcher
# No running service uses the network of the sandboxes yet, so Compose skips it.
docker network inspect kumoren_sandbox > /dev/null 2>&1 || docker compose create sandbox
echo "Kumoren hub: http://127.0.0.1:4000 (token: KUMOREN_TOKEN in $(pwd)/.env)"
