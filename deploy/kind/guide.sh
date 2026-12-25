#!/bin/bash
# Installs a second Kumoren in the cluster of up.sh with the commands of
# docs/guide/install.md. Run up.sh first: its PostgreSQL, S3 server and model
# stand-in play what a company brings, with a database and a bucket of their own.
set -euo pipefail
cd "$(dirname "$0")/../.."
kube() { kubectl --context kind-kumoren --namespace kumoren "$@"; }
kubectl config use-context kind-kumoren >/dev/null
forward=
trap '[ -z "$forward" ] || kill "$forward" 2>/dev/null; rm -f kumoren.env kumoren.yaml' EXIT
[ ! -e kumoren.env ] && [ ! -e kumoren.yaml ] || {
  trap - EXIT
  echo "kumoren.env or kumoren.yaml is here already: they may be of a real installation" >&2
  exit 1
}

kube exec deploy/postgres -- createdb --username kumoren guide
kube exec deploy/garage -- /garage bucket create guide
kube exec deploy/garage -- /garage bucket allow --read --write --owner guide \
  --key GK6b756d6f72656e2d6761726167652d31
password="$(kube get secret postgres -o 'go-template={{.data.POSTGRES_PASSWORD | base64decode}}')"

export NAMESPACE=guide REPO=guide.local/kumoren
TAG="$(date +%s)"
export TAG
export DATABASE_URL="postgres://kumoren:$password@postgres.kumoren:5432/guide"
export KUMOREN_S3_URL=http://garage.kumoren:3900 KUMOREN_S3_REGION=garage KUMOREN_S3_BUCKET=guide
export KUMOREN_S3_ACCESS_KEY=GK6b756d6f72656e2d6761726167652d31
KUMOREN_S3_SECRET_KEY="$(kube get secret garage -o 'go-template={{.data.KEY | base64decode}}')"
export KUMOREN_S3_SECRET_KEY
export KUMOREN_MODEL_URL=http://provider.kumoren:8080/v1 KUMOREN_MODEL_KEY=stand-in KUMOREN_MODEL=synthetic-model
export KUMOREN_INPUT_PRICE=1000000 KUMOREN_OUTPUT_PRICE=1000000
export KUMOREN_CONTEXT_TOKENS=32000 KUMOREN_MAX_OUTPUT_TOKENS=1000
export KUMOREN_BUDGET_MICRO=1000000 KUMOREN_TURN_LIMIT_MICRO=100000

python3 scripts/guide.py build
# The guide pushes to a registry. This cluster takes the images directly.
for part in hub engine launcher migrate sandbox; do
  kind load docker-image --name kumoren "$REPO/$part:$TAG"
done
python3 scripts/guide.py kubernetes
kubectl --namespace "$NAMESPACE" port-forward service/kumoren-hub 4000:4000 >/dev/null &
forward=$!
for _ in $(seq 30); do
  curl -fsS -m 5 -o /dev/null http://127.0.0.1:4000/healthz && break
  sleep 2
done
python3 scripts/guide.py check
echo "ok: the install guide installs"
