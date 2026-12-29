#!/bin/bash
# The drill of deploy/restore-drill.sh in the throwaway cluster of up.sh: it
# removes the release, the database and every sandbox, and restores them.
set -euo pipefail
cd "$(dirname "$0")"
kubectl_cmd=(kubectl --context kind-kumonren --namespace kumonren)
kube() { "${kubectl_cmd[@]}" "$@"; }
. ./secrets.sh
values="$(mktemp)"
export KUMONREN_PLATFORM=kubernetes KUMONREN_CONTEXT=kind-kumonren
export KUMONREN_NAMESPACE=kumonren KUMONREN_RELEASE=kumonren KUMONREN_VALUES="$values"
KUMONREN_URL=http://127.0.0.1:4002
LAUNCHER_URL=http://127.0.0.1:4102
# The stand-in is not a part of the installation and stays.
SENDS_KEPT=yes
MORE_SECRETS=KUMONREN_S3_SECRET_KEY

tunnels=()
close_tunnels() {
  [ "${#tunnels[@]}" -eq 0 ] || kill "${tunnels[@]}" 2>/dev/null || true
  tunnels=()
}
leave() {
  close_tunnels
  rm -f "$values"
}
trap leave EXIT
# Right after an upgrade a tunnel may lead to the old pod, so try a new one.
tunnel() { # SERVICE LOCAL_PORT PORT PATH
  local opened
  for _ in {1..10}; do
    "${kubectl_cmd[@]}" port-forward "service/$1" "$2:$3" >/dev/null 2>&1 &
    opened=$!
    sleep 2
    if curl -fsS -m 10 -o /dev/null "http://127.0.0.1:$2$4"; then
      tunnels+=("$opened")
      return
    fi
    kill "$opened" 2>/dev/null || true
  done
  echo "$1 does not answer" >&2
  exit 1
}
reach() {
  close_tunnels
  tunnel kumonren-hub 4002 4000 /healthz
  tunnel kumonren-launcher 4102 4100 /readyz
}

secret() { kube get secret kumonren -o "go-template={{.data.$1 | base64decode}}"; }
provider_admin() {
  kube exec deployment/provider -- curl -fsS -m 15 -X "$1" "http://127.0.0.1:8080$2" \
    -H 'content-type: application/json' ${3:+-d "$3"}
}
hub_operator() { kube exec deployment/kumonren-hub -- /app/entrypoint.sh run "$@"; }
sql() { kube exec deployment/postgres -- psql -U kumonren -d kumonren -XAtc "$1"; }
pg_text() { kube exec --stdin deployment/postgres -- pg_restore --file - <"$1"; }
gone() { # SELECTOR: waits until the last of these pods is away
  kube wait --for=delete pod -l "$1" --timeout 120s >/dev/null 2>&1 ||
    [ -z "$(kube get pods -l "$1" -o name)" ]
}
engines() { # COUNT
  kube scale deployment/kumonren-engine --replicas="$1" >/dev/null
  kube rollout status deployment/kumonren-engine --timeout 90s
}
stop_engine() {
  engines 0
  gone app.kubernetes.io/component=engine
}
start_engine() { engines 1; }
receive_sends() {
  kube patch secret kumonren --type=merge \
    -p '{"stringData":{"KUMONREN_SEND_URL":"http://provider:8080/send"}}' >/dev/null
}
destroy() {
  close_tunnels
  # The backup met the Job of the migrations, so the restore meets the other mode.
  helm get values kumonren --kube-context kind-kumonren --namespace kumonren -o json |
    jq '.migrate.mode = "initContainer"' >"$values"
  helm uninstall kumonren --kube-context kind-kumonren --namespace kumonren --wait --timeout 3m
  kube delete pods,persistentvolumeclaims -l kumonren.dev/sandbox --timeout 120s
  # Its data goes with its pod.
  kube delete deployment postgres garage
  gone app=postgres
  gone app=garage
  kube delete secret kumonren postgres garage
}
prepare() {
  create_secrets
  receive_sends
  kube apply -f postgres.yaml -f garage.yaml
  kube rollout status deployment/postgres --timeout 180s
  kube rollout status deployment/garage --timeout 180s
}

receive_sends
# From nothing, so that the tunnel cannot lead to the old pod.
kube scale deployment/kumonren-hub --replicas=0 >/dev/null
gone app.kubernetes.io/component=hub
kube scale deployment/kumonren-hub --replicas=1 >/dev/null
kube rollout status deployment/kumonren-hub --timeout 120s
reach
. ../restore-drill.sh
