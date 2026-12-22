#!/bin/sh
# The check of deploy/smoke.sh against the hub in kind.
set -eu
cd "$(dirname "$0")"
kube() { kubectl --context kind-kumoren --namespace kumoren "$@"; }
KUMOREN_TOKEN="$(kube get secret kumoren -o 'go-template={{.data.KUMOREN_TOKEN | base64decode}}')"
KUMOREN_URL=http://127.0.0.1:4001
export KUMOREN_TOKEN KUMOREN_URL
kube port-forward service/kumoren-hub 4001:4000 >/dev/null &
trap 'kill $!' EXIT
curl -fsS --retry 20 --retry-delay 1 --retry-connrefused -o /dev/null "$KUMOREN_URL/healthz"
../smoke.sh
