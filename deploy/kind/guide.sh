#!/bin/bash
# Installs a second Kumonren in the cluster of up.sh with the commands of
# docs/guide/install.md. Run up.sh first: its PostgreSQL, S3 server and model
# stand-in play what a company brings, with a database and a bucket of their own.
set -euo pipefail
cd "$(dirname "$0")/../.."
kube() { kubectl --context kind-kumonren --namespace kumonren "$@"; }
kubectl config use-context kind-kumonren >/dev/null
forward=
trap '[ -z "$forward" ] || kill "$forward" 2>/dev/null; rm -f kumonren.env kumonren.yaml' EXIT
[ ! -e kumonren.env ] && [ ! -e kumonren.yaml ] || {
  trap - EXIT
  echo "kumonren.env or kumonren.yaml is here already: they may be of a real installation" >&2
  exit 1
}

kube exec deploy/postgres -- createdb --username kumonren guide
kube exec deploy/garage -- /garage bucket create guide
kube exec deploy/garage -- /garage bucket allow --read --write --owner guide \
  --key GK6b756d6f6e72656e2d67617261676531
password="$(kube get secret postgres -o 'go-template={{.data.POSTGRES_PASSWORD | base64decode}}')"

export NAMESPACE=guide REPO=guide.local/kumonren
TAG="$(date +%s)"
export TAG
export DATABASE_URL="postgres://kumonren:$password@postgres.kumonren:5432/guide"
export KUMONREN_S3_URL=http://garage.kumonren:3900 KUMONREN_S3_REGION=garage KUMONREN_S3_BUCKET=guide
export KUMONREN_S3_ACCESS_KEY=GK6b756d6f6e72656e2d67617261676531
KUMONREN_S3_SECRET_KEY="$(kube get secret garage -o 'go-template={{.data.KEY | base64decode}}')"
export KUMONREN_S3_SECRET_KEY
export KUMONREN_MODEL_URL=http://provider.kumonren:8080/v1 KUMONREN_MODEL_KEY=stand-in KUMONREN_MODEL=synthetic-model
export KUMONREN_INPUT_PRICE=1000000 KUMONREN_OUTPUT_PRICE=1000000
export KUMONREN_CONTEXT_TOKENS=32000 KUMONREN_MAX_OUTPUT_TOKENS=1000
export KUMONREN_BUDGET_MICRO=1000000 KUMONREN_TURN_LIMIT_MICRO=100000

python3 scripts/guide.py build
# The guide pushes to a registry. This cluster takes the images directly.
for part in hub engine launcher migrate sandbox; do
  kind load docker-image --name kumonren "$REPO/$part:$TAG"
done
python3 scripts/guide.py kubernetes
kubectl --namespace "$NAMESPACE" port-forward service/kumonren-hub 4000:4000 >/dev/null &
forward=$!
for _ in $(seq 30); do
  curl -fsS -m 5 -o /dev/null http://127.0.0.1:4000/healthz && break
  sleep 2
done
python3 scripts/guide.py check
echo "ok: the install guide installs"
