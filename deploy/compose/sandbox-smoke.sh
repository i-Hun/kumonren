#!/bin/bash
# The checks of deploy/sandbox-smoke.sh for the OpenShell driver, then what only
# Compose has: the gateway refuses strangers and may restart.
set -euo pipefail
cd "$(dirname "$0")"
. ./.env
LAUNCHER_URL=http://127.0.0.1:4100
FORBIDDEN="http://hub:4000/healthz http://172.17.0.1:4100/healthz http://127.0.0.1:17670
  http://host.docker.internal:4000 http://169.254.169.254/ https://example.com/"
# The exact name: the name of one sandbox may begin with that of another.
container() {
  docker ps --all --quiet --filter "label=openshell.ai/sandbox-name=$1" \
    --filter label=openshell.ai/isolation-role=sandbox
}
disk() {
  docker inspect "$(container "$1")" \
    --format '{{range .Mounts}}{{if eq .Destination "/sandbox"}}{{.Name}}{{end}}{{end}}'
}
holders() {
  docker ps --all --filter "volume=$(disk "$1")" --format '{{.Label "openshell.ai/sandbox-name"}}' | sort -u
}
crash() {
  echo "DIAGNOSTIC, the old crash would kill the first of these, wanted $1:"
  docker ps --format '{{.Names}}' | grep -- "$1" | grep -v supervisor
  docker kill "$(container "$1")" >/dev/null
  expect "it is dead" false "$(docker inspect --format '{{.State.Running}}' "$(container "$1")")"
  sleep 3
}
extra() {
  local direct
  # An empty ListSandboxes straight to OpenShell, as any program here could send.
  direct="$(printf '\0\0\0\0\0' | curl -skS -m 10 --http2 -D - -o /dev/null --data-binary @- \
    -H 'content-type: application/grpc' -H 'te: trailers' \
    https://127.0.0.1:17670/openshell.v1.OpenShell/ListSandboxes | tr -d '\r' | sed -n 's/^grpc-status: //p')"
  expect "OpenShell without a certificate" 16 "$direct"
  docker compose restart openshell >/dev/null 2>&1
  for _ in 1 2 3 4 5 6; do [ "$(api PUT "$one")" = ' 204' ] && break; sleep 2; done
  expect "files survive a restart of the gateway" kept "$(out 'cat ~/file')"
  api POST "$one/stop" >/dev/null
  lost_start "$one"
  docker compose restart launcher >/dev/null 2>&1
  for _ in 1 2 3 4 5 6; do [ "$(api PUT "$one")" = ' 204' ] && break; sleep 2; done
  expect "files survive a restart of the launcher during a start" kept "$(out 'cat ~/file')"
}
leave() { :; }
(
  . ../sandbox-smoke.sh
  volume="$(disk "$one")"
  expect "remove the disk" ' 204' "$(api DELETE "$one")"
  left() { docker volume ls --quiet --filter "name=${volume:?}"; }
  for _ in {1..30}; do [ -z "$(left)" ] && break; sleep 1; done
  expect "no volume is left" '' "$(left)"
)
./agent-smoke.sh
