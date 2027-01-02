#!/bin/bash
# The drill of deploy/restore-drill.sh in Compose. It DESTROYS this installation
# with its sandboxes, and restores it.
set -euo pipefail
cd "$(dirname "$0")"
export KUMONREN_PLATFORM=compose
KUMONREN_URL=http://127.0.0.1:4000
LAUNCHER_URL=http://127.0.0.1:4100
# The stand-in goes with the stand.
SENDS_KEPT=no
# The personal agent, and a receiver of its tool `send`. restore.sh reads both too.
export COMPOSE_FILE="$PWD/compose.yaml:$PWD/personal.yaml"
export KUMONREN_SEND_URL=http://provider:8080/send
# The drill answers questions of the agent before and after the restore.
export KUMONREN_AUTONOMY=read

secret() { sed -n "s/^$1=//p" .env; }
provider_admin() {
  docker compose exec -T provider curl -fsS -m 15 -X "$1" "http://127.0.0.1:8080$2" \
    -H 'content-type: application/json' ${3:+-d "$3"} </dev/null
}
hub_operator() { docker compose exec -T hub /app/entrypoint.sh run "$@" </dev/null; }
sql() { docker compose exec -T postgres psql -U kumonren -d kumonren -XAtc "$1" </dev/null; }
pg_text() { docker compose exec -T postgres pg_restore --file - <"$1"; }
stop_engine() { docker compose stop engine; }
start_engine() { docker compose up --detach --no-deps --wait engine; }
destroy() {
  local own=label=kumonren.dev/installation=kumonren
  docker ps --all --quiet --filter "$own" | xargs -r docker rm --force --volumes >/dev/null
  docker compose down --volumes --remove-orphans
  docker network ls --quiet --filter "$own" | xargs -r docker network rm >/dev/null
  docker volume ls --quiet --filter "$own" | xargs -r docker volume rm >/dev/null
  rm .env
}
prepare() {
  # Secrets are not in a backup. The key of the model may be a new one, but the
  # keys of MCP servers in the database open only with the old secret.
  (umask 077 && printf 'KUMONREN_MODEL_KEY=%s\nKUMONREN_MCP_SECRET=%s\n' \
    "$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')" "$mcp_secret" >.env)
}
reach() { :; }

docker compose up --detach --no-deps --force-recreate --wait hub engine
# `destroy` removes the .env that holds them.
mcp_secret="$(secret KUMONREN_MCP_SECRET)" mcp_session_key="$(secret KUMONREN_MCP_SESSION_KEY)"
MORE_SECRETS="KUMONREN_MCP_SECRET KUMONREN_MCP_SESSION_KEY KUMONREN_GARAGE_KEY KUMONREN_WEBHOOK_SECRET"
. ../restore-drill.sh
[ "$(secret KUMONREN_MCP_SECRET)" = "$mcp_secret" ] || fail "the restore changed KUMONREN_MCP_SECRET"
[ "$(secret KUMONREN_MCP_SESSION_KEY)" != "$mcp_session_key" ] ||
  fail "the restore kept the old KUMONREN_MCP_SESSION_KEY"
[ -n "$(docker compose ps --status running --quiet mcp-gateway)" ] || fail "the gateway of MCP does not run"
echo "compose restore drill: ok"
