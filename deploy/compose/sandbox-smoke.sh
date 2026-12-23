#!/bin/bash
# The checks of deploy/sandbox-smoke.sh for the OpenShell driver, then what only
# Compose has: the gateway refuses strangers and may restart.
set -euo pipefail
cd "$(dirname "$0")"
. ./.env
LAUNCHER_URL=http://127.0.0.1:4100
FORBIDDEN="http://hub:4000/healthz http://172.17.0.1:4100/healthz http://127.0.0.1:17670
  http://host.docker.internal:4000 http://169.254.169.254/ https://example.com/"
WRITABLE="/sandbox /tmp"
crash() {
  local container
  container="$(docker ps --format '{{.Names}}' | grep -- "$1" | grep -v supervisor | head -1)"
  docker kill "$container" >/dev/null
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
}
leave() { :; }
( . ../sandbox-smoke.sh )
./agent-smoke.sh
