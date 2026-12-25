#!/bin/sh
# Starts Kumonren in a throwaway Kubernetes cluster on this computer.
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
kube() { kubectl --context kind-kumonren --namespace kumonren "$@"; }
. deploy/kind/secrets.sh

kind get clusters 2>/dev/null | grep -qx kumonren ||
  kind create cluster --name kumonren --image "$node" --config deploy/kind/cluster.yaml --wait 120s
running="$(kube version -o json | jq -r .serverVersion.gitVersion)"
[ "$running" = "v$version" ] || {
  echo "The cluster runs $running, not v$version. Set KUBERNETES or remove it: kind delete cluster --name kumonren" >&2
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
  docker build -f deploy/app.Dockerfile --build-arg "APP=$app" -t "kumonren-$app:$tag" \
    --secret id=HEXPM_READ_API_KEY,env=HEXPM_READ_API_KEY .
done
docker build -f deploy/migrate.Dockerfile -t "kumonren-migrate:$tag" .
docker build -f deploy/sandbox.Dockerfile -t "kumonren-sandbox:$tag" .
for part in hub engine launcher migrate sandbox; do
  kind load docker-image --name kumonren "kumonren-$part:$tag"
done

if ! kube get secret kumonren >/dev/null 2>&1; then
  create_secrets
elif ! kube get secret garage >/dev/null 2>&1; then
  echo "This cluster is older than its S3 server. Remove it: kind delete cluster --name kumonren" >&2
  exit 1
else
  kube patch secret kumonren --type=merge -p '{"stringData":{"KUMONREN_MODEL_URL":"http://provider:8080/v1","KUMONREN_CONTEXT_TOKENS":"32000","KUMONREN_TURN_REQUEST_LIMIT":"12","KUMONREN_MODEL_PROFILE":"guided"}}'
fi
# A cluster of an earlier run has no keys for MCP servers yet.
if [ -z "$(kube get secret kumonren -o 'jsonpath={.data.KUMONREN_MCP_SECRET}')" ]; then
  key() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }
  kube patch secret kumonren --type=merge \
    -p "{\"stringData\":{\"KUMONREN_MCP_SECRET\":\"$(key)\",\"KUMONREN_MCP_SESSION_KEY\":\"$(key)\"}}"
fi
kube apply -f deploy/kind/provider.yaml
kube apply -f deploy/kind/postgres.yaml
kube apply -f deploy/kind/garage.yaml
kube rollout status deployment/provider --timeout 180s
kube rollout status deployment/postgres --timeout 180s
kube rollout status deployment/garage --timeout 180s
# The restore drill answers questions of the agent, so this level asks them.
# Here the operator is also the cluster administrator. Keep the two installs separate.
helm template kumonren deploy/admission --namespace kumonren --kube-version "$version" \
  -f deploy/helm/kumonren/values.yaml --set "images.sandbox=kumonren-sandbox:$tag" |
  kube apply -f -
helm upgrade --install kumonren deploy/helm/kumonren \
  --kube-context kind-kumonren --namespace kumonren --wait --timeout 2m \
  --set "images.hub=kumonren-hub:$tag" --set "images.migrate=kumonren-migrate:$tag" \
  --set "images.engine=kumonren-engine:$tag" \
  --set launcher.enabled=true --set "images.launcher=kumonren-launcher:$tag" \
  --set mcp.enabled=true \
  --set hub.autonomy=read \
  --set "images.sandbox=kumonren-sandbox:$tag"
echo "Kumonren runs in kind. Check it: deploy/kind/smoke.sh. Remove it: kind delete cluster --name kumonren"
