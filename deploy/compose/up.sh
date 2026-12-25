#!/bin/sh
# Starts Kumoren on this computer. The first run creates secrets in .env.
set -eu
cd "$(dirname "$0")"
. ./secrets.sh
add_secrets
# Opens the keys of MCP servers in the database, so it is as old as they are. A
# restore makes no new one: keep it yourself.
add KUMOREN_MCP_SECRET "$(secret)"
# These synthetic values point at the stand-in of compose.yaml. For a real model
# put the OpenAI-compatible URL and its key, the model, its price and your
# limits (money in microdollars) into .env.
add KUMOREN_MODEL_URL http://provider:8080/v1
add KUMOREN_MODEL_KEY "$(secret)"
add KUMOREN_MODEL_TIMEOUT_SECONDS 20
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
# Hosts at which programs may hear of their turns. This one is the stand-in too.
add KUMOREN_WEBHOOK_HOSTS provider:8080
# Agents ask nobody before they change, send or delete something through a tool.
# `reversible`: they ask before what cannot be taken back. `read`: before each
# change too. The marks of the tools say which is which (docs/adr/0079-autonomy.md).
add KUMOREN_AUTONOMY full
# Sandboxes reach nothing. To open hosts for all of them, over HTTPS and only at
# public addresses, list them here: SANDBOX_HOSTS=pypi.org,files.pythonhosted.org
# What was refused is in: docker compose logs launcher
add SANDBOX_HOSTS ""
docker build -f ../sandbox.Dockerfile -t kumoren-sandbox ../..
docker compose up --build --detach --wait hub engine provider launcher mcp-gateway
echo "Kumoren hub: http://127.0.0.1:4000 (token: KUMOREN_TOKEN in $(pwd)/.env)"
echo "Web search for agents: ./deploy/compose/web.sh on"
