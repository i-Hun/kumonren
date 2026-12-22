#!/bin/sh
# Starts Kumoren on this computer. The first run creates secrets in .env.
set -eu
cd "$(dirname "$0")"
secret() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }
touch .env
chmod 600 .env
add() { grep -q "^$1=" .env || printf '%s=%s\n' "$1" "$2" >> .env; }
for name in POSTGRES_PASSWORD KUMOREN_TOKEN LAUNCHER_TOKEN KUMOREN_ENGINE_TOKEN KUMOREN_TURN_KEY; do
  add "$name" "$(secret)"
done
# These synthetic values only let the hub start: no provider answers at that
# address. Put the OpenAI-compatible URL and its key, the model, its price and
# your limits (microdollars) into .env.
add KUMOREN_MODEL_URL http://provider.invalid/v1
add KUMOREN_MODEL_KEY "$(secret)"
add KUMOREN_MODEL_TIMEOUT_SECONDS 120
add KUMOREN_MODEL synthetic-model
add KUMOREN_PRICE_VERSION synthetic-1
add KUMOREN_INPUT_PRICE 1000000
add KUMOREN_OUTPUT_PRICE 1000000
add KUMOREN_MAX_OUTPUT_TOKENS 1000
add KUMOREN_BUDGET_MICRO 1000000
add KUMOREN_TURN_LIMIT_MICRO 100000
docker build -f ../sandbox.Dockerfile -t kumoren-sandbox ../..
docker compose up --build --detach --wait hub launcher
echo "Kumoren hub: http://127.0.0.1:4000 (token: KUMOREN_TOKEN in $(pwd)/.env)"
