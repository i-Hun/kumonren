#!/bin/bash
# The checks of deploy/sandbox-smoke.sh for the Docker driver, then what only
# Compose has: the parts around the sandboxes may be made anew.
set -euo pipefail
cd "$(dirname "$0")"
. ./.env
../browser-smoke.sh kumonren-sandbox
../documents-smoke.sh kumonren-sandbox
LAUNCHER_URL=http://127.0.0.1:4100
# The launcher and the hub have other names for a proxy than for a sandbox.
FORBIDDEN="http://hub:4000/healthz http://launcher:4100/readyz http://172.17.0.1:4100/healthz
  http://host.docker.internal:4000 http://169.254.169.254/ https://1.1.1.1/ https://example.com/"
# The two in /dev are memory of the sandbox, not files of this computer.
WRITABLE="/dev/mqueue /dev/shm /sandbox /tmp"
# A public service that answers with the address in the name.
INSIDE=10-1-2-3.sslip.io
INSIDE_DENIED='Deny: Private Range.*10-1-2-3\.sslip\.io'
allow() { SANDBOX_HOSTS="$1" docker compose up --detach --wait --no-deps launcher >/dev/null 2>&1; }
# The gate has the launcher refuse a host, the proxy behind refuses an address.
denials() { docker compose logs --no-log-prefix launcher egress; }
container() { docker ps --all --quiet --filter "label=kumonren.dev/sandbox=$1"; }
disk() {
  docker inspect "$(container "$1")" \
    --format '{{range .Mounts}}{{if eq .Destination "/sandbox"}}{{.Name}}{{end}}{{end}}'
}
holders() {
  docker ps --all --filter "volume=$(disk "$1")" --format '{{.Label "kumonren.dev/sandbox"}}' | sort -u
}
crash() {
  docker kill "$(container "$1")" >/dev/null
  expect "it is dead" false "$(docker inspect --format '{{.State.Running}}' "$(container "$1")")"
}
extra() {
  local direct
  expect "the last end is told" '"Error" 137' "$(
    api GET "$one/diagnostics" | sed 's/ 200$//' | jq -r '.previous.container | "\"\(.reason)\" \(.exit_code)"')"
  direct="$(docker inspect --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$(container "$two")")"
  run "$two" 10 'python3 -m http.server 8000 >/dev/null 2>&1 &
    sleep 1' >/dev/null
  expect "a server in the other sandbox" yes \
    "$(run "$two" 10 'curl -sSf -m 4 -o /dev/null http://localhost:8000/ && echo yes' | sed 's/ 200$//' | jq -r .output | grep .)"
  refused "no way to the other sandbox" "curl -sS -m 4 --noproxy '*' http://$direct:8000/"
  refused "no way to the questions of the gate" \
    "curl -sSf -m 4 -X POST -d '{}' http://launcher:4100/v1/gate/caller"
  # The recipe of the image, as the agent runs it, under the limits of a sandbox.
  local recipe
  recipe=$(cat <<'RECIPE'
cd /tmp && python3 -c 'print(open("/usr/local/share/kumonren/browser.md").read().split("```sh\n")[1].split("```")[0])' | bash
RECIPE
  )
  expect "a browser works" 'sandbox test' \
    "$(run "$one" 90 "$recipe" | sed 's/ 200$//' | jq -r .output | grep . | tail -1)"
  told "a refusal is logged under the whole name" "sandbox $one denied: "
  # Its new container has no place in the network of any sandbox until a command.
  docker compose up --detach --wait --no-deps --force-recreate gate >/dev/null 2>&1
  refused "a host after the gate is made anew" 'curl -sSf -m 4 https://after.example.com/'
  told "the new gate asks the launcher" "sandbox $one denied: after\.example\.com"
  api POST "$one/stop" >/dev/null
  lost_start "$one"
  docker compose restart launcher >/dev/null 2>&1
  for _ in 1 2 3 4 5 6; do [ "$(api PUT "$one")" = ' 204' ] && break; sleep 2; done
  expect "files survive a restart of the launcher during a start" kept "$(out 'cat ~/file')"
}
leave() { :; }
# A new installation opens every public host.
allow ""
(
  . ../sandbox-smoke.sh
  volume="$(disk "$one")"
  expect "remove the disk" ' 204' "$(api DELETE "$one")"
  left() {
    docker volume ls --quiet --filter "name=${volume:?}"
    docker network ls --quiet --filter "label=kumonren.dev/sandbox=$one"
  }
  expect "no volume and no network is left" '' "$(left)"
)
./agent-smoke.sh
../../test/scenarios/mcp_work/run.py
