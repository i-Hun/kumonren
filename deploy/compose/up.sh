#!/bin/sh
# Starts Kumoren on this computer. The first run creates secrets in .env.
set -eu
cd "$(dirname "$0")"
secret() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }
touch .env
chmod 600 .env
add() { grep -q "^$1=" .env || printf '%s=%s\n' "$1" "$2" >> .env; }
for name in POSTGRES_PASSWORD KUMOREN_TOKEN LAUNCHER_TOKEN KUMOREN_ENGINE_TOKEN KUMOREN_TURN_KEY \
  KUMOREN_MCP_SECRET KUMOREN_MCP_SESSION_KEY; do
  add "$name" "$(secret)"
done
# These synthetic values point at the stand-in of compose.yaml. For a real model
# put the OpenAI-compatible URL and its key, the model, its price and your
# limits (money in microdollars) into .env.
add KUMOREN_MODEL_URL http://provider:8080/v1
add KUMOREN_MODEL_KEY "$(secret)"
add KUMOREN_MODEL_TIMEOUT_SECONDS 20
add KUMOREN_CLAIM_SECONDS 10
add KUMOREN_MODEL synthetic-model
# `free` for a strong model, `guided` for a weaker or local one.
add KUMOREN_MODEL_PROFILE guided
add KUMOREN_PRICE_VERSION synthetic-1
add KUMOREN_INPUT_PRICE 1000000
add KUMOREN_OUTPUT_PRICE 1000000
add KUMOREN_MAX_OUTPUT_TOKENS 1000
add KUMOREN_CONTEXT_TOKENS 32000
add KUMOREN_BUDGET_MICRO 1000000
add KUMOREN_TURN_LIMIT_MICRO 100000
add KUMOREN_TURN_REQUEST_LIMIT 12
# Sandboxes reach nothing. To open hosts for all of them, over HTTPS and only at
# public addresses, list them here: SANDBOX_HOSTS=pypi.org,files.pythonhosted.org
# What was refused is in: docker compose logs launcher
add SANDBOX_HOSTS ""
docker build -f ../sandbox.Dockerfile -t kumoren-sandbox ../..
docker compose up --build --detach --wait hub engine provider launcher mcp-gateway
echo "Kumoren hub: http://127.0.0.1:4000 (token: KUMOREN_TOKEN in $(pwd)/.env)"
echo "Web search for agents: ./deploy/compose/web.sh on"
