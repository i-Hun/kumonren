#!/bin/bash
# Run after up.sh. Only the fixtures use the kind administrator's rights.
set -euo pipefail
cd "$(dirname "$0")"
. ./secrets.sh
context=kind-kumonren
ns="kumonren-restricted-$RANDOM-$RANDOM"
installer="system:serviceaccount:$ns:installer"
probe="system:serviceaccount:$ns:probe"
fail() { echo "restricted smoke: $*" >&2; exit 1; }
kube() { kubectl --context "$context" --namespace "$ns" "$@"; }
operator() { kube --as="$installer" "$@"; }
preflight() { ../helm/preflight.sh "$ns" "$context" "$installer"; }
release() {
  HELM_DRIVER=secret helm --kube-context "$context" --namespace "$ns" --kube-as-user "$installer" "$@"
}

# up.sh loads all three images with the same tag. Its migration Job is already gone.
hub=$(kubectl --context "$context" -n kumonren get deployment kumonren-hub \
  -o 'jsonpath={.spec.template.spec.containers[?(@.name=="hub")].image}')
[[ $hub == kumonren-hub:?* ]] || fail 'run deploy/kind/up.sh first'
tag=${hub#kumonren-hub:}
chart=(kumonren ../helm/kumonren -f ../helm/restricted.yaml
  --set "images.hub=$hub" --set "images.engine=kumonren-engine:$tag" --set "images.migrate=kumonren-migrate:$tag")
wait_flags=(--wait --timeout 3m)
render() {
  release template "${chart[@]}" --include-crds --kube-version "${KUBERNETES:-1.32.1}" "$@" |
    yq -o=json '.' - | jq -se --arg ns "$ns" '
      (map([.apiVersion, .kind, .metadata.name]) | sort) == [
        ["apps/v1", "Deployment", "kumonren-engine"],
        ["apps/v1", "Deployment", "kumonren-hub"],
        ["v1", "Service", "kumonren-hub"]]
      and all(.[]; (.metadata.namespace // $ns) == $ns)
      and all(.[] | select(.kind == "Deployment") | .spec.template.spec;
        .automountServiceAccountToken == false and .securityContext.runAsNonRoot == true
        and all(.containers[], .initContainers[]?;
          .securityContext.privileged != true and .securityContext.allowPrivilegeEscalation == false
          and (.securityContext.capabilities.drop | index("ALL") != null)))
      and any(.[]; .kind == "Deployment" and .metadata.name == "kumonren-hub"
        and .spec.strategy.type == "Recreate"
        and any(.spec.template.spec.initContainers[]?; .name == "migrate"))' >/dev/null ||
    fail 'unexpected resources or pod configuration in the restricted chart'
}
render --set engine.concurrency=1
render --is-upgrade --set engine.concurrency=2

# Arm cleanup only after exclusive creation. Never adopt or delete an existing namespace.
forwards=()
forward_log=
leave() {
  for pid in "${forwards[@]}"; do kill "$pid" 2>/dev/null || true; done
  if [[ -n $forward_log ]]; then rm -f "$forward_log"; fi
  kube delete namespace "$ns" --timeout 3m >/dev/null
}
kube create namespace "$ns" --save-config >/dev/null
trap leave EXIT
create_secrets "$ns" >/dev/null
[[ $(kube get namespace "$ns" -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}') == restricted ]] ||
  fail 'restricted admission is not enforced'
kube create -f postgres.yaml -f garage.yaml -f provider.yaml >/dev/null
kube create serviceaccount installer >/dev/null
kube create -f restricted-role.yaml >/dev/null
if denied=$(preflight 2>&1); then fail 'preflight passed before the RoleBinding'; fi
[[ $denied == 'preflight: denied get secrets; ask the administrator to check the namespace Role and RoleBinding' ]] ||
  fail 'preflight did not give a clean permission denial'
echo 'ok: preflight denied the unbound installer without exposing diagnostics'
kube create rolebinding restricted-installer --role=restricted-installer --serviceaccount="$ns:installer" >/dev/null

# Keep test traffic separate: the Helm installer cannot even list pods.
kube create serviceaccount probe >/dev/null
kube create -f - >/dev/null <<'END'
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: probe
rules:
  - apiGroups: [""]
    resources: [services, pods]
    verbs: [get, list]
  - apiGroups: [""]
    resources: [pods/portforward]
    verbs: [get, create]
END
kube create rolebinding probe --role=probe --serviceaccount="$ns:probe" >/dev/null
for fixture in postgres garage provider; do
  kube rollout status "deployment/$fixture" --timeout 180s >/dev/null
done

forbidden() {
  local answer
  if answer=$(operator auth can-i "$@" 2>/dev/null) || [[ ${answer%% *} != no ]]; then
    fail "expected a denial for $*"
  fi
}
preflight
for resource in namespaces clusterroles clusterrolebindings customresourcedefinitions \
  validatingadmissionpolicies validatingadmissionpolicybindings roles rolebindings jobs pods; do
  forbidden create "$resource"
done
forbidden list nodes
forbidden list pods
forbidden get secrets --namespace kumonren

# Read the live Deployment, not just the values in Helm's history.
concurrency() {
  operator get deployment kumonren-engine -o json | jq -e --arg value "$1" '
    .status.observedGeneration == .metadata.generation and
    any(.spec.template.spec.containers[] | select(.name == "engine").env[];
        .name == "KUMONREN_ENGINE_CONCURRENCY" and .value == $value)' >/dev/null ||
    fail "engine did not roll out with concurrency $1"
}
release install "${chart[@]}" --set engine.concurrency=1 "${wait_flags[@]}" >/dev/null
concurrency 1
preflight
release upgrade "${chart[@]}" --set engine.concurrency=2 "${wait_flags[@]}" >/dev/null
concurrency 2
release rollback kumonren 1 "${wait_flags[@]}" >/dev/null
concurrency 1
echo 'ok: the restricted installer changed the engine and rolled it back'

# Let kubectl choose unused loopback ports, even with the regular smoke running.
forward_log=$(mktemp)
forward() { # SERVICE PORT
  local port
  : >"$forward_log"
  kubectl --context "$context" --namespace "$ns" --as="$probe" \
    port-forward --address 127.0.0.1 "service/$1" ":$2" >>"$forward_log" &
  forwards+=("$!")
  for _ in {1..30}; do
    port=$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9]*\) .*/\1/p' "$forward_log")
    if [[ -n $port ]]; then
      forwarded="http://127.0.0.1:$port"
      return
    fi
    sleep 1
  done
  fail "cannot forward $1"
}
forward provider 8080
provider=$forwarded
provider_admin() {
  curl -fsS -m 15 -X "$1" "$provider$2" -H 'content-type: application/json' ${3:+-d "$3"}
}
forward kumonren-hub 4000
KUMONREN_URL=$forwarded
KUMONREN_TOKEN=$(operator get secret kumonren -o 'go-template={{.data.KUMONREN_TOKEN | base64decode}}')
id=$ns
. ../turns.sh
stub restricted ''
ask personal restricted
answered restricted
echo 'ok: a personal turn reached the private WireMock provider and answered'
release uninstall kumonren "${wait_flags[@]}" >/dev/null
echo 'kind restricted smoke: ok'
