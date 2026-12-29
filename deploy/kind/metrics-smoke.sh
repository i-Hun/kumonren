#!/bin/bash
# A throwaway Prometheus reads the metrics of the installation in kind and runs
# the alert rules of the chart. Cut application connections but keep the direct
# election session: losing that session must stop the hub, not report metrics.
# Both services must become unready without a restart and the alert must fire. Needs jq.
set -euo pipefail
cd "$(dirname "$0")"
kube() { kubectl --context kind-kumonren --namespace kumonren "$@"; }
database() { # true|false
  kube exec deployment/postgres -- psql -U kumonren -d postgres -XqAtc \
    "alter database kumonren with allow_connections $1" \
    -c "select pg_terminate_backend(a.pid) from pg_stat_activity a
        where a.datname = 'kumonren' and not $1
          and not exists (
            select from pg_locks l where l.pid = a.pid and l.database = a.datid
              and l.locktype = 'advisory' and l.granted
              and l.classid = 170219 and l.objid = 74 and l.objsubid = 2
          )" >/dev/null
}
leave() {
  database true || true
  kube delete -f prometheus.yaml --ignore-not-found --wait=false >/dev/null || true
  kube delete configmap prometheus --ignore-not-found >/dev/null || true
}
trap leave EXIT
ask() { # PATH
  kube exec deployment/prometheus -- wget -qO- "http://127.0.0.1:9090/api/v1/$1"
}
results() { # QUERY without spaces or signs that a URL escapes
  ask "query?query=$1" | jq '.data.result | length'
}
until_true() { # SECONDS DESCRIPTION COMMAND...
  local end=$((SECONDS + $1)) what="$2"
  shift 2
  until "$@" >/dev/null 2>&1; do
    if [ "$SECONDS" -ge "$end" ]; then
      echo "failed: $what" >&2
      ask alerts >&2 || true
      exit 1
    fi
    sleep 2
  done
  echo "ok: $what"
}
has() { [ "$(results "$1")" -gt 0 ]; }
firing() { # ALERT
  ask alerts | jq -e --arg name "$1" \
    '.data.alerts[] | select(.labels.alertname == $name and .state == "firing")'
}
restarts() { # COMPONENT
  kube get pods -l "app.kubernetes.io/component=$1" \
    -o 'jsonpath={.items[*].status.containerStatuses[*].restartCount}'
}
not_ready() { # COMPONENT
  kube wait --for=condition=Ready=false pod \
    -l "app.kubernetes.io/component=$1" --timeout 90s >/dev/null
  echo "ok: the $1 is not ready"
}

kube create configmap prometheus --from-file=prometheus.yml \
  --from-file=alerts.yaml=../helm/kumonren/alerts.yaml --dry-run=client -o yaml |
  kube apply -f - >/dev/null
kube apply -f prometheus.yaml >/dev/null
kube rollout status deployment/prometheus --timeout 120s >/dev/null

all_up() { [ "$(results 'up==1')" = 3 ]; }
until_true 90 "hub, engine and launcher give metrics" all_up
for name in kumonren_turns kumonren_turn_queue_age_seconds \
  kumonren_model_errors_total kumonren_budget_spent_microusd \
  kumonren_engine_turns_total kumonren_sandboxes_awake \
  kumonren_sandbox_errors_total; do
  until_true 30 "$name" has "$name"
done
until_true 30 "the turns of the checks before are counted" \
  has 'kumonren_turns_finished_recent%7Bstate=%22done%22%7D%3E0'
# No label beyond these fixed words: nothing about a person leaves.
labels="$(ask 'labels?match%5B%5D=%7B__name__=~%22kumonren_.*%22%7D' |
  jq -r '.data | sort | join(" ")')"
[ "$labels" = "__name__ instance job kind operation outcome state" ] || {
  echo "failed: unexpected labels: $labels" >&2
  exit 1
}
echo "ok: the labels carry nothing about a person"
if firing KumonrenDatabaseDown >/dev/null 2>&1; then
  echo "failed: the alert fires while the database works" >&2
  exit 1
fi

hub_restarts="$(restarts hub)"
engine_restarts="$(restarts engine)"
database false
not_ready hub
not_ready engine
# The rule waits a minute, longer than liveness needs to restart a container.
until_true 150 "the alert KumonrenDatabaseDown fires" firing KumonrenDatabaseDown
[ "$(restarts hub) $(restarts engine)" = "$hub_restarts $engine_restarts" ] || {
  echo "failed: liveness restarted a container without a database" >&2
  exit 1
}
echo "ok: nothing was restarted"
database true
kube rollout status deployment/kumonren-hub --timeout 120s >/dev/null
kube rollout status deployment/kumonren-engine --timeout 120s >/dev/null
echo "kind metrics: ok"
