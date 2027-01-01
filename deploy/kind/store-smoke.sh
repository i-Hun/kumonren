#!/bin/bash
# After up.sh: moves the secrets of the installation into OpenBao, so that the hub,
# the engine, the launcher and the migrations sign in with the Kubernetes
# authentication of the store, as docs/guide/secrets.md says. Then a turn runs a
# command in a sandbox. Needs jq and openssl. Once per cluster: afterwards the
# Secret holds places, not values.
set -euo pipefail
cd "$(dirname "$0")"
kube() { kubectl --context kind-kumonren --namespace kumonren "$@"; }
store() { kubectl --context kind-kumonren --namespace store "$@"; }
in_store() { store exec deployment/openbao -- "$@"; }
fail() { echo "store smoke: $*" >&2; exit 1; }
secret() { kube get secret kumonren -o "go-template={{.data.$1 | base64decode}}"; }
[[ $(secret DATABASE_URL) != vault:* ]] || fail 'the Secret already holds places'

dir="$(mktemp -d)"
tunnel=''
leave() {
  [[ -z $tunnel ]] || kill "$tunnel" 2>/dev/null || true
  rm -f "$dir"/{ca.key,ca.crt,ca.srl,tls.key,tls.crt,tls.csr,names}
  rmdir "$dir"
}
trap leave EXIT

# A certificate authority of its own, as a company has one.
key=(-newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes)
openssl req -x509 "${key[@]}" -days 2 -subj /CN=store-smoke-ca \
  -keyout "$dir/ca.key" -out "$dir/ca.crt" 2>/dev/null
openssl req "${key[@]}" -subj /CN=openbao -keyout "$dir/tls.key" -out "$dir/tls.csr" 2>/dev/null
printf 'subjectAltName=DNS:openbao.store.svc,IP:127.0.0.1\nextendedKeyUsage=serverAuth\n' >"$dir/names"
openssl x509 -req -in "$dir/tls.csr" -CA "$dir/ca.crt" -CAkey "$dir/ca.key" -CAcreateserial \
  -days 2 -extfile "$dir/names" -out "$dir/tls.crt" 2>/dev/null

kubectl --context kind-kumonren create namespace store >/dev/null
store create secret generic openbao-tls --from-file="$dir/tls.crt" --from-file="$dir/tls.key" \
  --from-file="$dir/ca.crt" >/dev/null
store apply -f store.yaml >/dev/null
store rollout status deployment/openbao --timeout 180s >/dev/null
# `status` ends with 2 when the store answers and is still sealed.
answers=''
for _ in {1..30}; do
  code=0
  in_store bao status >/dev/null 2>&1 || code=$?
  if [[ $code == 2 ]]; then answers=yes && break; fi
  sleep 1
done
[[ -n $answers ]] || fail 'the store does not answer'
keys="$(in_store bao operator init -key-shares=1 -key-threshold=1 -format=json)"
in_store bao operator unseal "$(jq -er '.unseal_keys_b64[0]' <<<"$keys")" >/dev/null
root="$(jq -er .root_token <<<"$keys")"
bao() { in_store env "BAO_TOKEN=$root" bao "$@"; }
bao secrets enable -path=secret -version=2 kv >/dev/null
bao auth enable kubernetes >/dev/null
bao write auth/kubernetes/config kubernetes_host=https://kubernetes.default.svc >/dev/null

# The path of each secret, as the guide splits them: PATH NAME...
places='{}'
move() {
  local path=$1 name fields=()
  shift
  for name; do
    fields+=("$name=$(secret "$name")")
    places=$(jq -c --arg name "$name" --arg place "vault:secret/data/kumonren/$path#$name" \
      '.[$name] = $place' <<<"$places")
  done
  bao kv put "secret/kumonren/$path" "${fields[@]}" >/dev/null
}
token="$(secret KUMONREN_TOKEN)"
move hub KUMONREN_TOKEN KUMONREN_TURN_KEY KUMONREN_MODEL_KEY KUMONREN_MCP_SECRET \
  KUMONREN_S3_ACCESS_KEY KUMONREN_S3_SECRET_KEY
move engine KUMONREN_ENGINE_TOKEN
move launcher LAUNCHER_TOKEN
move database DATABASE_URL

role() { # NAME PATH...
  local name=$1 path
  shift
  for path; do echo "path \"secret/data/kumonren/$path\" { capabilities = [\"read\"] }"; done |
    store exec -i deployment/openbao -- env "BAO_TOKEN=$root" bao policy write "kumonren-$name" - >/dev/null
  bao write "auth/kubernetes/role/kumonren-$name" policies="kumonren-$name" token_type=batch token_ttl=1m \
    bound_service_account_names="kumonren-$name" bound_service_account_namespaces=kumonren >/dev/null
}
role hub hub engine launcher database
role engine engine
role launcher launcher
role migrate database
# The chart makes the account of the launcher.
for name in hub engine migrate; do kube create serviceaccount "kumonren-$name" >/dev/null; done

kube create configmap store-authorities --from-file="$dir/ca.crt" >/dev/null
kube patch secret kumonren --type=merge -p "$(jq -c '{stringData: .}' <<<"$places")" >/dev/null
# A Job of the migrations signs in with a role of its own. A restore leaves them in
# a container of the hub, which signs in as the hub.
helm upgrade kumonren ../helm/kumonren --kube-context kind-kumonren --namespace kumonren \
  --reuse-values --wait --timeout 4m --set migrate.mode=job \
  --set vault.address=https://openbao.store.svc:8200 --set vault.authorities=store-authorities \
  --set vault.hub.role=kumonren-hub --set vault.hub.serviceAccount=kumonren-hub \
  --set vault.engine.role=kumonren-engine --set vault.engine.serviceAccount=kumonren-engine \
  --set vault.migrate.role=kumonren-migrate --set vault.migrate.serviceAccount=kumonren-migrate \
  --set vault.launcher.role=kumonren-launcher >/dev/null
for name in hub engine launcher; do
  kube rollout status "deployment/kumonren-$name" --timeout 180s >/dev/null
done
echo 'ok: the hub, the engine and the launcher started with places of the store'

login() { # ROLE SERVICE_ACCOUNT: prints the token of the store
  local jwt
  jwt="$(kube create token "$2")"
  in_store bao write -field=token auth/kubernetes/login "role=$1" "jwt=$jwt"
}
reads() { in_store env "BAO_TOKEN=$1" bao read "secret/data/kumonren/$2" >/dev/null 2>&1; }
engine="$(login kumonren-engine kumonren-engine)"
reads "$engine" engine || fail 'the engine cannot read its own path'
! reads "$engine" hub || fail 'the engine read the secrets of the hub'
! login kumonren-hub kumonren-engine >/dev/null 2>&1 || fail 'the engine signed in as the hub'
echo 'ok: the role of the engine reads its own path and no other'

kube port-forward service/kumonren-hub 4002:4000 >/dev/null 2>&1 &
tunnel=$!
export KUMONREN_URL=http://127.0.0.1:4002 KUMONREN_TOKEN="$token"
for _ in {1..30}; do
  curl -fsS -m 5 -o /dev/null "$KUMONREN_URL/healthz" 2>/dev/null && break
  sleep 1
done
id="store-$(date +%s)"
provider_admin() {
  kube exec deployment/provider -- curl -fsS -m 15 -X "$1" "http://127.0.0.1:8080$2" \
    -H 'content-type: application/json' ${3:+-d "$3"}
}
. ../turns.sh
# What the command prints is in no other part of the request.
stub plan '' bash "{\"command\":\"printf %s-%s ran $id\"}"
stub plan "ran-$id"
ask plan plan
deadline=$((SECONDS + 240))
while :; do
  turn=$(latest)
  case $(jq -r .state <<<"$turn") in
    done) break ;;
    waiting)
      card="/turns/$(jq -er .turn_id <<<"$turn")/approvals/$(jq -er .approval.id <<<"$turn")"
      hub_api "$card" -d "$(jq -c '{decision:"approve",action_digest:.approval.action_digest}' <<<"$turn")" >/dev/null
      ;;
    failed | stopped) fail "the turn ended: $turn" ;;
  esac
  ((SECONDS < deadline)) || fail "the turn did not end: $turn"
  sleep 1
done
answered plan
echo 'ok: a turn ran a command in a sandbox with the secrets of the store'
