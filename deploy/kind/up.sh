#!/bin/sh
# Starts Kumoren in a throwaway Kubernetes cluster on this computer.
# Needs Docker, kind, kubectl, Helm and jq. Run it again to install your changes.
# KUBERNETES=1.32.1 takes the oldest version the charts accept.
set -eu
cd "$(dirname "$0")/../.."
version="${KUBERNETES:-1.35.8}"
case "$version" in
1.32.1) digest=6afef2b7f69d627ea7bf27ee6696b6868d18e03bf98167c420df486da4662db6 ;;
1.35.8) digest=07b2536e30b803ed61d1677a79df6115f798ce64c80f9e22f6ed45afd09323c0 ;;
*) echo "KUBERNETES must be 1.32.1 or 1.35.8, not $version" >&2 && exit 1 ;;
esac
node="kindest/node:v$version@sha256:$digest"
tag="$(date +%s)"
secret() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }
kube() { kubectl --context kind-kumoren --namespace kumoren "$@"; }

kind get clusters 2>/dev/null | grep -qx kumoren ||
  kind create cluster --name kumoren --image "$node" --config deploy/kind/cluster.yaml --wait 120s
running="$(kube version -o json | jq -r .serverVersion.gitVersion)"
[ "$running" = "v$version" ] || {
  echo "The cluster runs $running, not v$version. Set KUBERNETES or remove it: kind delete cluster --name kumoren" >&2
  exit 1
}
# The network plugin in the 1.32.1 image lets a pod reach the Kubernetes API past
# its NetworkPolicy. Take the plugin of the 1.35.8 image.
if [ "$version" = 1.32.1 ]; then
  kube -n kube-system set image daemonset/kindnet \
    kindnet-cni=docker.io/kindest/kindnetd:v20260820-69b56db7@sha256:526969f0a1a7a788a7a96f53a4ad3b51607bde7bb2841edf52a02916e8d52650
  kube -n kube-system rollout status daemonset/kindnet --timeout 180s
fi
for app in hub engine launcher; do
  docker build -f deploy/app.Dockerfile --build-arg "APP=$app" -t "kumoren-$app:$tag" \
    --secret id=HEXPM_READ_API_KEY,env=HEXPM_READ_API_KEY .
done
docker build -f deploy/migrate.Dockerfile -t "kumoren-migrate:$tag" .
docker build -f deploy/sandbox.Dockerfile -t "kumoren-sandbox:$tag" .
for part in hub engine launcher migrate sandbox; do
  kind load docker-image --name kumoren "kumoren-$part:$tag"
done

if ! kube get secret kumoren >/dev/null 2>&1; then
  password="$(secret)"
  kube apply -f - <<END
apiVersion: v1
kind: Namespace
metadata:
  name: kumoren
  labels:
    pod-security.kubernetes.io/enforce: restricted
---
apiVersion: v1
kind: Secret
metadata:
  name: postgres
stringData:
  POSTGRES_PASSWORD: $password
---
apiVersion: v1
kind: Secret
metadata:
  name: kumoren
stringData:
  DATABASE_URL: postgres://kumoren:$password@postgres:5432/kumoren
  KUMOREN_TOKEN: $(secret)
  KUMOREN_ENGINE_TOKEN: $(secret)
  KUMOREN_TURN_KEY: $(secret)
  LAUNCHER_TOKEN: $(secret)
  KUMOREN_MODEL_URL: "http://provider:8080/v1"
  KUMOREN_MODEL_KEY: $(secret)
  KUMOREN_MODEL_TIMEOUT_SECONDS: "30"
  KUMOREN_MODEL: "synthetic-model"
  KUMOREN_MODEL_PROFILE: "guided"
  KUMOREN_PRICE_VERSION: "synthetic-1"
  KUMOREN_INPUT_PRICE: "1000000"
  KUMOREN_OUTPUT_PRICE: "1000000"
  KUMOREN_MAX_OUTPUT_TOKENS: "1000"
  KUMOREN_CONTEXT_TOKENS: "32000"
  KUMOREN_BUDGET_MICRO: "1000000"
  KUMOREN_TURN_LIMIT_MICRO: "100000"
  KUMOREN_TURN_REQUEST_LIMIT: "12"
END
else
  kube patch secret kumoren --type=merge -p '{"stringData":{"KUMOREN_MODEL_URL":"http://provider:8080/v1","KUMOREN_CONTEXT_TOKENS":"32000","KUMOREN_TURN_REQUEST_LIMIT":"12","KUMOREN_MODEL_PROFILE":"guided"}}'
fi
kube apply -f deploy/kind/provider.yaml
kube apply -f deploy/kind/postgres.yaml
kube rollout status deployment/provider --timeout 180s
kube rollout status deployment/postgres --timeout 180s
# Here the operator is also the cluster administrator. Keep the two installs separate.
helm template kumoren deploy/admission --namespace kumoren --kube-version "$version" \
  -f deploy/helm/kumoren/values.yaml --set "images.sandbox=kumoren-sandbox:$tag" |
  kube apply -f -
helm upgrade --install kumoren deploy/helm/kumoren \
  --kube-context kind-kumoren --namespace kumoren --wait --timeout 2m \
  --set "images.hub=kumoren-hub:$tag" --set "images.migrate=kumoren-migrate:$tag" \
  --set "images.engine=kumoren-engine:$tag" \
  --set launcher.enabled=true --set "images.launcher=kumoren-launcher:$tag" \
  --set "images.sandbox=kumoren-sandbox:$tag"
echo "Kumoren runs in kind. Check it: deploy/kind/smoke.sh. Remove it: kind delete cluster --name kumoren"
