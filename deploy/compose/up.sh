#!/bin/sh
# Starts Kumonren on this computer. The first run creates secrets in .env.
set -eu
cd "$(dirname "$0")"
. ./secrets.sh
# Held while .env is read and written: web.sh must not change it in between.
lock_web_search || exit 1
# Only a new installation gets the open hosts: an update opens nothing.
new=
if env_needs_install_defaults; then new=1; fi
prepare_web_search || {
  echo "Web search setup: could not record the installer choice in .env." >&2
  exit 1
}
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
# For one whole answer: a long one of a real model takes minutes.
add KUMONREN_MODEL_TIMEOUT_SECONDS 180
add KUMONREN_MODEL synthetic-model
# `free` for a strong model, `guided` for a weaker or local one.
add KUMONREN_MODEL_PROFILE guided
add KUMONREN_PRICE_VERSION synthetic-1
add KUMONREN_INPUT_PRICE 1000000
add KUMONREN_OUTPUT_PRICE 1000000
add KUMONREN_MAX_OUTPUT_TOKENS 1000
add KUMONREN_CONTEXT_TOKENS 64000
# A new installation stops at 1000 dollars a day and has no end in all. Without a
# day limit the budget of all is what stops it. The day limit is written first: a
# run that ends between the two leaves the small budget below, never an endless one.
if [ -n "$new" ]; then
  add KUMONREN_DAY_BUDGET_MICRO 1000000000
  add KUMONREN_BUDGET_MICRO 1000000000000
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
# The hosts that sandboxes reach. A new .env starts with *, every public host; any
# other stays closed until you list hosts. A page that an agent reads can talk it
# into sending data to any host that is open: name hosts in place of * to restrict
# it, or nothing to close the network. What was refused is in:
# docker compose logs launcher
[ -z "$new" ] || add SANDBOX_HOSTS "*"
add SANDBOX_HOSTS ""
# The stand-in knows only the demo that compares two reports. With a model of
# your own this is the personal agent.
# As Compose reads it: the last line, without its quotes.
model=${KUMONREN_MODEL:-$(sed -n 's/^KUMONREN_MODEL=//p' .env | tail -n 1 | sed "s/^\([\"']\)\(.*\)\1$/\2/")}
if [ "$model" != synthetic-model ]; then
  add KUMONREN_REPORT_A ""
  add KUMONREN_REPORT_B ""
elif grep -q '^KUMONREN_REPORT_[AB]=$' .env; then
  rm -f .env.tmp
  (umask 077 && grep -v '^KUMONREN_REPORT_[AB]=$' .env >.env.tmp)
  mv .env.tmp .env
fi
note_own_addresses
# Free while images build. The setup of web search takes it again and reads anew.
exec 8<&-
docker build -f ../sandbox.Dockerfile -t kumonren-sandbox ../..
docker compose up --build --detach --wait hub engine provider launcher mcp-gateway
remove_earlier_services "${COMPOSE_PROJECT_NAME:-kumonren}"
published=$(docker compose port hub 4000)
echo "Kumonren hub: http://localhost:${published##*:} (token: KUMONREN_TOKEN in $(pwd)/.env)"
configure_web_search web/server.json docker compose || :
echo "Web search for agents: ./deploy/compose/web.sh on|off"
