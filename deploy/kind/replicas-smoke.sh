#!/bin/bash
# Replaces and kills the parts of a replicated installation while people ask. Run it
# after up.sh, last: it moves the throwaway installation to an empty database under
# the operator CloudNativePG. Needs jq, room for nine more pods and the manifest of
# the operator in a file, which you download and check yourself:
#   CNPG_MANIFEST=cnpg-1.30.3.yaml deploy/kind/replicas-smoke.sh
set -euo pipefail
: "${CNPG_MANIFEST:?the manifest of CloudNativePG, see the head of this script}"
CNPG_MANIFEST=$(realpath "$CNPG_MANIFEST")
cd "$(dirname "$0")"
kube() { kubectl --context kind-kumonren --namespace kumonren "$@"; }
fail() { echo "replicas smoke: $*" >&2; exit 1; }
state=$(mktemp -d)
asker=
leave() {
  [ -z "$asker" ] || kill "$asker" 2>/dev/null || true
  rm -rf -- "$state"
}
trap leave EXIT
until_true() { # SECONDS DESCRIPTION COMMAND...
  local end=$((SECONDS + $1)) what=$2
  shift 2
  until "$@" >/dev/null 2>&1; do
    ((SECONDS < end)) || fail "not in time: $what"
    sleep 1
  done
}
# From inside the cluster: a port-forward would hang on one pod.
inside() { kube exec deployment/provider -c provider -- curl -fsS -m 15 "$@"; }
token=$(kube get secret kumonren -o 'go-template={{.data.KUMONREN_TOKEN | base64decode}}')
hub() { # PATH [CURL OPTION...]
  local path=$1
  shift
  inside "http://kumonren-hub:4000/api/v1/sessions/$path" -H "authorization: Bearer $token" "$@"
}

kubectl --context kind-kumonren apply --server-side -f "$CNPG_MANIFEST" >/dev/null
kubectl --context kind-kumonren -n cnpg-system rollout status deployment/cnpg-controller-manager --timeout 180s
password=$(kube get secret postgres -o 'go-template={{.data.POSTGRES_PASSWORD | base64decode}}')
kube apply -f - >/dev/null <<END
apiVersion: v1
kind: Secret
metadata:
  name: postgres-ha-owner
type: kubernetes.io/basic-auth
stringData: {username: kumonren, password: $password}
END
# The webhook of the operator may take a moment.
until_true 60 'the operator takes the cluster' kube apply -f postgres-cluster.yaml
kube wait --for=condition=Ready cluster.postgresql.cnpg.io/postgres-ha --timeout 600s
kube patch secret kumonren --type=merge -p \
  "{\"stringData\":{\"DATABASE_URL\":\"postgres://kumonren:$password@postgres-ha-rw:5432/kumonren\"}}" >/dev/null
# The old hubs would go on with the old database.
kube scale deployment/kumonren-hub --replicas=0 >/dev/null
kube wait --for=delete pod -l app.kubernetes.io/component=hub --timeout 120s >/dev/null 2>&1 || true
helm upgrade kumonren ../helm/kumonren --kube-context kind-kumonren --namespace kumonren \
  --reset-then-reuse-values -f ../helm/replicated.yaml --set engine.replicas=2 \
  --set hub.resources.requests.cpu=100m --set engine.resources.requests.cpu=50m \
  --wait --timeout 5m >/dev/null

# Slow answers, so that turns are open at every moment.
inside -X POST http://127.0.0.1:8080/__admin/mappings -H 'content-type: application/json' -d '{
  "priority":1,"request":{"method":"POST","urlPath":"/v1/chat/completions",
    "bodyPatterns":[{"contains":"replicas-question"}]},
  "response":{"status":200,"fixedDelayMilliseconds":6000,
    "headers":{"content-type":"application/json"},"jsonBody":{"model":"synthetic-model",
      "usage":{"prompt_tokens":100,"completion_tokens":10},
      "choices":[{"message":{"role":"assistant","content":"replicas-answer"}}]}}}' >/dev/null

ask_all_the_time() { # PHASE
  local number=0 name
  while [ ! -e "$state/stop" ]; do
    number=$((number + 1))
    name="replicas-$1-$number"
    # A browser tries again too, and the key makes that safe.
    until hub "$name/messages" -H 'content-type: application/json' \
      -H "idempotency-key: $name" -d '{"text":"replicas-question"}' >/dev/null 2>&1; do
      sleep 1
    done
    echo "$name" >>"$state/$1"
    sleep 1
  done
}
begin() { # PHASE
  rm -f "$state/stop"
  : >"$state/$1"
  ask_all_the_time "$1" &
  asker=$!
  sleep 10
}
finish() { # PHASE FAILURES_ALLOWED
  local name turn left failed=0 count
  sleep 5
  touch "$state/stop"
  wait "$asker"
  asker=
  count=$(wc -l <"$state/$1")
  while read -r name; do
    left=$((SECONDS + 180))
    while :; do
      turn=$(hub "$name" </dev/null 2>/dev/null | jq -r '.messages[-1].turn.state // "queued"' || echo unknown)
      case $turn in
        done) break ;;
        failed | stopped) failed=$((failed + 1)); echo "$name is $turn" >&2; break ;;
      esac
      ((SECONDS < left)) || fail "$name is still $turn"
      sleep 1
    done
  done <"$state/$1"
  echo "$1: $count turns, $failed failed"
  [ "$2" = yes ] || [ "$failed" = 0 ] || fail "turns failed during $1"
}
pods() { kube get pods -l "app.kubernetes.io/component=$1${2:-}" -o json |
  jq -r '.items[] | select(.metadata.deletionTimestamp == null) | .metadata.name'; }
gone() { kube delete pod "$1" --grace-period=0 --force >/dev/null 2>&1; }

begin upgrade
kube rollout restart deployment/kumonren-hub deployment/kumonren-engine deployment/kumonren-launcher >/dev/null
for part in hub engine launcher; do
  kube rollout status "deployment/kumonren-$part" --timeout 900s
done
finish upgrade no

begin loss
for hub_pod in $(pods hub); do
  # One of them led.
  gone "$hub_pod"
  kube rollout status deployment/kumonren-hub --timeout 180s
done
active=$(pods launcher ,kumonren.dev/active=true)
[ "$(wc -w <<<"$active")" = 1 ] || fail "not one launcher works: $active"
gone "$active"
began=$SECONDS
until_true 45 'another launcher works' inside http://kumonren-launcher:4100/readyz
echo "another launcher worked after $((SECONDS - began)) s"
next=$(pods launcher ,kumonren.dev/active=true)
[ "$next" != "$active" ] && [ -n "$next" ] || fail 'no other launcher took over'
kube rollout status deployment/kumonren-launcher --timeout 180s
gone "$(pods egress | head -1)"
[ -n "$(kube get endpointslices -l kubernetes.io/service-name=kumonren-egress -o json |
  jq -r '.items[].endpoints[]? | select(.conditions.ready) | .addresses[0]')" ] ||
  fail 'no egress was left'
finish loss no

# Nobody promotes here: the operator does. An answer that comes from the model while
# there is no database cannot be stored, so an open turn may fail and is counted.
begin failover
primary() { kube get cluster.postgresql.cnpg.io/postgres-ha -o 'jsonpath={.status.currentPrimary}'; }
old=$(primary)
began=$SECONDS
gone "$old"
until_true 180 'a standby is the primary' eval '[ -n "$(primary)" ] && [ "$(primary)" != "$old" ]'
echo "failover: $old -> $(primary) after $((SECONDS - began)) s"
kube rollout status deployment/kumonren-hub --timeout 300s
echo "failover: every hub ready after $((SECONDS - began)) s"
finish failover yes
begin after
finish after no
kube wait --for=condition=Ready cluster.postgresql.cnpg.io/postgres-ha --timeout 600s >/dev/null
echo 'replicas smoke: ok'
