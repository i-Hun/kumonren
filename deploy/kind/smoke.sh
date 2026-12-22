#!/bin/sh
# The check of deploy/smoke.sh against the hub in kind.
set -eu
cd "$(dirname "$0")"
kube() { kubectl --context kind-kumoren --namespace kumoren "$@"; }
KUMOREN_TOKEN="$(kube get secret kumoren -o 'go-template={{.data.KUMOREN_TOKEN | base64decode}}')"
KUMOREN_URL=http://127.0.0.1:4001
export KUMOREN_TOKEN KUMOREN_URL
# Right after an upgrade the tunnel may lead to the old pod, so try a new one.
for _ in 1 2 3 4 5 6 7 8 9 10; do
  kube port-forward service/kumoren-hub 4001:4000 >/dev/null 2>&1 &
  tunnel=$!
  trap 'kill "$tunnel" 2>/dev/null || true' EXIT
  sleep 2
  if curl -fsS -m 5 -o /dev/null "$KUMOREN_URL/healthz"; then
    ../smoke.sh
    exit
  fi
  kill "$tunnel" 2>/dev/null || true
done
echo "the hub does not answer" >&2
exit 1
