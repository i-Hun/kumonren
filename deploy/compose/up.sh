#!/bin/sh
# Starts Kumonren on this computer. The first run creates secrets in .env.
set -eu
cd "$(dirname "$0")"
. ./secrets.sh
new=
[ -s .env ] || new=1
add_secrets
# Opens the keys of MCP servers in the database, so it is as old as they are. A
# restore makes no new one: keep it yourself.
add KUMONREN_MCP_SECRET "$(secret)"
# These synthetic values point at the stand-in of compose.yaml. For a real model
# put the OpenAI-compatible URL and its key, the model, its price and your
# limits (money in microdollars) into .env. For providers with their own format
# or several keys, see models.yaml.
add KUMONREN_MODEL_URL http://provider:8080/v1
add KUMONREN_MODEL_KEY "$(secret)"
add KUMONREN_MODEL_TIMEOUT_SECONDS 20
add KUMONREN_MODEL synthetic-model
# `free` for a strong model, `guided` for a weaker or local one.
add KUMONREN_MODEL_PROFILE guided
add KUMONREN_PRICE_VERSION synthetic-1
add KUMONREN_INPUT_PRICE 1000000
add KUMONREN_OUTPUT_PRICE 1000000
add KUMONREN_MAX_OUTPUT_TOKENS 1000
add KUMONREN_CONTEXT_TOKENS 64000
# A new installation stops at 20 dollars a day and has no end in all. Without a
# day limit the budget of all is what stops it.
if [ -n "$new" ]; then
  add KUMONREN_BUDGET_MICRO 1000000000000
  add KUMONREN_DAY_BUDGET_MICRO 20000000
fi
add KUMONREN_BUDGET_MICRO 1000000
add KUMONREN_TURN_LIMIT_MICRO 100000
add KUMONREN_TURN_REQUEST_LIMIT 1000
# Hosts at which programs may hear of their turns. This one is the stand-in too.
add KUMONREN_WEBHOOK_HOSTS provider:8080
# Agents ask nobody before they change, send or delete something through a tool.
# `reversible`: they ask before what cannot be taken back. `read`: before each
# change too. The marks of the tools say which is which.
add KUMONREN_AUTONOMY full
# The hosts that sandboxes reach, over HTTPS and only at public addresses: at
# first those of code and packages. Add yours to the list, or empty it to close
# the network. What was refused is in: docker compose logs launcher
add SANDBOX_HOSTS "$code_hosts"
docker build -f ../sandbox.Dockerfile -t kumonren-sandbox ../..
docker compose up --build --detach --wait hub engine provider launcher mcp-gateway
echo "Kumonren hub: http://127.0.0.1:4000 (token: KUMONREN_TOKEN in $(pwd)/.env)"
echo "Web search for agents: ./deploy/compose/web.sh on"
