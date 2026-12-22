#!/bin/sh
# Starts Kumoren on this computer. The first run creates secrets in .env.
set -eu
cd "$(dirname "$0")"
secret() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }
touch .env
chmod 600 .env
for name in POSTGRES_PASSWORD KUMOREN_TOKEN LAUNCHER_TOKEN; do
  grep -q "^$name=" .env || printf '%s=%s\n' "$name" "$(secret)" >> .env
done
docker build -f ../sandbox.Dockerfile -t kumoren-sandbox ../..
docker compose up --build --detach --wait hub launcher
echo "Kumoren hub: http://127.0.0.1:4000 (token: KUMOREN_TOKEN in $(pwd)/.env)"
