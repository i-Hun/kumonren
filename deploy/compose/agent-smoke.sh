#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
. ./.env
KUMONREN_URL=http://127.0.0.1:4000
LAUNCHER_URL=http://127.0.0.1:4100
personal() { docker compose -f compose.yaml -f personal.yaml "$@"; }
provider_admin() {
  personal exec -T provider curl -fsS -m 15 -X "$1" "http://127.0.0.1:8080$2" \
    -H 'content-type: application/json' ${3:+-d "$3"}
}
kill_engine() { personal kill engine; }
hub_operator() { personal exec -T hub /app/entrypoint.sh run "$@"; }
idle() { # [SECONDS]: starts a new launcher with this limit or the one of .env
  if [ $# -gt 0 ]; then export SANDBOX_IDLE_SECONDS="$1"; else unset SANDBOX_IDLE_SECONDS; fi
  personal up --detach --no-deps --wait launcher >/dev/null 2>&1
}
allow() { SANDBOX_HOSTS="$1" personal up --detach --no-deps --wait launcher >/dev/null 2>&1; }
revive_engine() { personal up --detach --no-deps --force-recreate --wait engine; }

trap 'docker compose up --detach --no-deps --force-recreate --wait hub engine' EXIT
personal up --detach --no-deps --force-recreate --wait hub engine
personal exec -T engine sh -ec 'test -n "$KUMONREN_HUB_URL" && test -z "${LAUNCHER_TOKEN+x}"'
echo "ok: the engine has no launcher token"
( . ../agent-smoke.sh )
( . ../trigger-smoke.sh )
