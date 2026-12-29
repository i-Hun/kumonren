#!/bin/bash
# Seeds a throwaway kind installation, then checks its data after reapplying this checkout.
set -euo pipefail
cd "$(dirname "$0")"
fail() { echo "upgrade smoke: $*" >&2; exit 1; }
invariant_failed() { printf 'UPGRADE CHECK FAILED: %s\n' "$1" >&2; exit 1; }

kubectl_cmd=(kubectl --context kind-kumonren --namespace kumonren)
helm_cmd=(helm --kube-context kind-kumonren --namespace kumonren)
kube() { "${kubectl_cmd[@]}" "$@"; }

state=$(mktemp -d)
tunnels=()
close_tunnels() {
  local pid
  for pid in "${tunnels[@]}"; do
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
  tunnels=()
}
trap 'close_tunnels; rm -rf -- "$state"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

forward() { # POD REMOTE_PORT HEALTH_PATH; sets forwarded_url
  local log="$state/forward-$2.log" pid port
  "${kubectl_cmd[@]}" port-forward --address 127.0.0.1 "pod/$1" ":$2" >"$log" 2>&1 &
  pid=$!
  tunnels+=("$pid")
  for _ in {1..10}; do
    sleep 2
    kill -0 "$pid" 2>/dev/null || break
    port=$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9][0-9]*\) -> .*$/\1/p' "$log")
    if [[ -n $port ]] && curl -fsS -m 10 -o /dev/null "http://127.0.0.1:$port$3"; then
      forwarded_url="http://127.0.0.1:$port"
      return
    fi
  done
  cat "$log" >&2
  fail "$1 does not answer"
}
probe() {
  forward "$hub_pod" 4000 /healthz
  local hub_url=$forwarded_url
  forward "$provider_pod" 8080 /__admin/health
  (
    export KUMONREN_URL="$hub_url" PROVIDER_URL="$forwarded_url" KUMONREN_TOKEN="$token"
    ./upgrade-probe.sh "$1" "$state"
    if [[ $1 == verify ]]; then
      ../smoke.sh
    fi
  )
  close_tunnels
}

# Select the ready pod running the expected release image, not a pod being replaced.
ready_pod() { # SELECTOR [CONTAINER IMAGE]
  kube get pods -l "$1" -o json | jq -ce --arg container "${2:-}" --arg image "${3:-}" '
    [.items[] | select(.metadata.deletionTimestamp == null)
      | select(any(.status.conditions[]?; .type == "Ready" and .status == "True"))
      | select($image == "" or any(.spec.containers[]; .name == $container and .image == $image))]
    | select(length == 1) | .[0]'
}
revision() {
  "${helm_cmd[@]}" status kumonren -o json |
    jq -er 'select(.info.status == "deployed") | .version | select(type == "number" and . > 0)'
}
namespace_uid() { kube get namespace kumonren -o 'jsonpath={.metadata.uid}'; }
migration_ledger() { # OUTPUT_FILE
  kube exec deployment/postgres -- psql -XAt -v ON_ERROR_STOP=1 -U kumonren -d kumonren \
    -c "select sha256 || ' ' || name from public.schema_migration" | LC_ALL=C sort >"$1" ||
    fail 'could not read migration ledger'
  LC_ALL=C awk '$0 !~ /^[0-9a-f]+ [^[:space:]]+[.]sql$/ || length($1) != 64 { exit 1 }' "$1" ||
    fail 'invalid migration ledger'
}
check_migration_ledger() {
  local old="$state/old-migrations" new="$state/new-migrations" missing
  missing=$(LC_ALL=C comm -23 "$old" "$new") || fail 'could not compare migration ledger entries'
  [[ -z $missing ]] || invariant_failed 'previous migration ledger entries were lost or changed'
  if diff -u "$state/expected-migrations" "$new"; then
    :
  elif [[ $? == 1 ]]; then
    invariant_failed 'target migration ledger does not match the checkout'
  else
    fail 'could not compare target migration ledger with the checkout'
  fi
}

parts=(hub engine launcher migrate sandbox)
services=(postgres garage provider)
release_pods='app.kubernetes.io/instance=kumonren,app.kubernetes.io/component'
declare -A old_refs old_services
check_installation() { # before | target
  local values part ref image_id pod runtime uid
  values=$("${helm_cmd[@]}" get values kumonren -o json)
  for part in "${parts[@]}"; do
    ref=$(jq -er --arg part "$part" '.images[$part] | strings' <<<"$values")
    [[ $ref =~ ^kumonren-$part:[0-9]+$ ]] || fail "unexpected $part image: $ref"
    image_id=$(docker image inspect --format '{{.Id}}' "$ref")
    [[ $image_id =~ ^sha256:[0-9a-f]{64}$ ]] || fail "missing local $part image ID"
    if [[ $1 == before ]]; then
      old_refs[$part]=$ref
    else
      # A build of the same source may reuse the image ID, but up.sh gives it a new tag.
      [[ ${old_refs[$part]} != "$ref" ]] || fail "$part image tag did not change"
    fi
    if [[ $part == hub || $part == engine || $part == launcher ]]; then
      pod=$(ready_pod "$release_pods=$part" "$part" "$ref") || fail "no unique ready $part pod for $ref"
      runtime=$(jq -er --arg part "$part" \
        '.status.containerStatuses[] | select(.name == $part and .ready) | .imageID' <<<"$pod")
      [[ $runtime =~ sha256:[0-9a-f]{64}$ ]] || fail "missing running $part image ID"
      if [[ $part == hub ]]; then
        hub_pod=$(jq -er '.metadata.name' <<<"$pod")
      fi
    fi
  done
  for part in "${services[@]}"; do
    pod=$(ready_pod "app=$part") || fail "no unique ready $part pod"
    # The database and object store use emptyDir. Recreating either pod loses its data.
    uid=$(jq -er '.metadata.uid' <<<"$pod")
    if [[ $1 == before ]]; then
      old_services[$part]=$uid
    else
      [[ ${old_services[$part]} == "$uid" ]] || fail "$part pod was replaced"
    fi
    if [[ $part == provider ]]; then
      provider_pod=$(jq -er '.metadata.name' <<<"$pod")
    fi
  done
}

old_namespace=$(namespace_uid)
[[ -n $old_namespace ]] || fail 'expected an existing kind installation'
old_revision=$(revision) || fail 'expected a deployed Helm release'
check_installation before
migration_ledger "$state/old-migrations"
[[ -s $state/old-migrations ]] || fail 'initial migration ledger is empty'
token=$(kube get secret kumonren -o 'go-template={{.data.KUMONREN_TOKEN | base64decode}}')
probe seed

./up.sh

[[ $(namespace_uid) == "$old_namespace" ]] || fail 'namespace was replaced'
new_revision=$(revision)
(( new_revision > old_revision )) || fail 'Helm revision did not advance'
check_installation target
migration_ledger "$state/new-migrations"
sh ../../scripts/migrate.sh --list-ledger | LC_ALL=C sort >"$state/expected-migrations" ||
  fail 'could not list expected migration ledger'
check_migration_ledger

probe verify
echo "upgrade smoke: ok (Helm revision $old_revision -> $new_revision)"
