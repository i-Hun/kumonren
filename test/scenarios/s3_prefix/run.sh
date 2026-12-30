#!/usr/bin/env bash
# Run from a checkout: bash test/scenarios/s3_prefix/run.sh
# Needs local Docker (BuildKit), Bash, GNU coreutils, curl with SigV4, jq,
# openssl, yq v4, Python 3.10+, and the usual build dependencies. Optional:
# HEXPM_READ_API_KEY for the normal hub build. For an already-running disposable
# kind cluster with the manifest's Garage and garage-acceptance NodePort, use
# SCENARIO_KIND_NAME=<name> with its private kubeconfig. With SCENARIO_NATIVE=1,
# put Gleam, BEAM, Elixir and PostgreSQL 18 client tools on PATH; this runs the hub
# shipment on the host and PostgreSQL in that cluster without Docker. Set
# SCENARIO_HUB_SHIPMENT to reuse a hub shipment built from this checkout.
# Garage has bucket-level permissions: this tests request scoping, not IAM.
set +x
set -euo pipefail
umask 077
export LC_ALL=C NO_PROXY=127.0.0.1,localhost no_proxy=127.0.0.1,localhost
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
for command in curl jq openssl python3 yq; do command -v "$command" >/dev/null; done
SCENARIO_KIND_NAME="${SCENARIO_KIND_NAME:-}"
SCENARIO_NATIVE="${SCENARIO_NATIVE:-0}"
if [ "$SCENARIO_NATIVE" = 1 ]; then
  [ -n "$SCENARIO_KIND_NAME" ] || { echo 'SCENARIO_NATIVE=1 requires SCENARIO_KIND_NAME' >&2; exit 1; }
else
  docker info >/dev/null
fi
SCENARIO_PROJECT="kumonren-s3-prefix-$(openssl rand -hex 6)"
SCENARIO_DIR="$(mktemp -d)"
SCENARIO_ROOT="$root"
export SCENARIO_PROJECT SCENARIO_DIR SCENARIO_STAND SCENARIO_GARAGE SCENARIO_HUB_GARAGE
export SCENARIO_KIND_NAME SCENARIO_NATIVE SCENARIO_ROOT
bucket_name="$SCENARIO_PROJECT"
bucket_created=no fixture_key='' db_created=no forward=''
session_id=0123456789abcdef0123456789abcdef
a=kumonren/shop b=kumonren/shop-old moved=kumonren/shop-moving
restored_a=kumonren/shop-restored restored_b=kumonren/shop-old-restored occupied=kumonren/occupied

fail() { echo "s3-prefix scenario: $*" >&2; exit 1; }
redact() {
  local line value values=()
  for value in "${pg_password:-}" "${access_key:-}" "${secret_key:-}"; do
    [ -z "$value" ] || values+=("$value")
  done
  while IFS= read -r line || [ -n "$line" ]; do
    for value in "${values[@]}"; do line="${line//"$value"/[redacted]}"; done
    printf '%s\n' "$line"
  done
}
leave() {
  local status=$? container
  if [ "$SCENARIO_NATIVE" = 1 ]; then
    for SCENARIO_STAND in a b; do
      if [ "$status" -ne 0 ] && [ -f "$SCENARIO_DIR/$SCENARIO_STAND.log" ]; then
        tail -n 35 "$SCENARIO_DIR/$SCENARIO_STAND.log" | redact >&2
      fi
      stop_rest
    done
    [ -z "$forward" ] || kill "$forward" 2>/dev/null || true
    if [ "$db_created" = yes ]; then
      kube delete pod "$SCENARIO_PROJECT-db" --wait=false >/dev/null || true
    fi
  else
    if [ "$status" -ne 0 ]; then
      for container in a b garage db; do
        if docker inspect "$SCENARIO_PROJECT-$container" >/dev/null 2>&1; then
          docker logs --tail 35 "$SCENARIO_PROJECT-$container" 2>&1 | redact >&2 || true
        fi
      done
    fi
    docker rm -fv "$SCENARIO_PROJECT-a" "$SCENARIO_PROJECT-b" \
      "$SCENARIO_PROJECT-garage" "$SCENARIO_PROJECT-db" >/dev/null 2>&1 || true
    docker network rm "$SCENARIO_PROJECT" >/dev/null 2>&1 || true
    docker image rm "$SCENARIO_PROJECT:hub" "$SCENARIO_PROJECT:migrate" >/dev/null 2>&1 || true
  fi
  if [ -n "$SCENARIO_KIND_NAME" ] && [ "$bucket_created" = yes ]; then
    if [ -s "$SCENARIO_DIR/s3.curl" ]; then
      foreign list >"$SCENARIO_DIR/cleanup" && foreign delete <"$SCENARIO_DIR/cleanup" || status=1
    fi
    garage bucket delete --yes "$bucket_name" >/dev/null || status=1
  fi
  if [ -n "$SCENARIO_KIND_NAME" ] && [ -n "$fixture_key" ]; then
    garage key delete --yes "$fixture_key" >/dev/null || status=1
  fi
  rm -rf -- "$SCENARIO_DIR"
  exit "$status"
}
trap leave EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# shellcheck source=test/scenarios/s3_prefix/adapter.sh
. "$here/adapter.sh"

secret() { openssl rand -hex 32; }
kube() { kubectl --context "kind-$SCENARIO_KIND_NAME" --namespace default "$@"; }
garage() {
  if [ -n "$SCENARIO_KIND_NAME" ]; then
    kube exec deployment/garage -c garage -- /garage "$@"
  else
    docker exec "$SCENARIO_PROJECT-garage" /garage "$@"
  fi
}
s3() { curl --disable -fsS --max-time 20 --config "$SCENARIO_DIR/s3.curl" "$@"; }
foreign() { python3 "$here/foreign.py" "$1" "$SCENARIO_DIR/s3.curl" "$bucket" "${@:2}"; }
seed_foreign() { tee -a "$SCENARIO_DIR/foreign.txt" | foreign seed; }

configure() { # STAND PREFIX [OLD_PREFIX]; distinct databases and hub credentials
  SCENARIO_STAND="$1"
  cp "$SCENARIO_DIR/$SCENARIO_STAND.base" "$SCENARIO_DIR/$SCENARIO_STAND.env"
  {
    printf 'KUMONREN_S3_PREFIX=%s\n' "$2"
    if [ "$#" -eq 3 ]; then
      printf 'KUMONREN_S3_OLD_PREFIX=%s\n' "$3"
    fi
  } >>"$SCENARIO_DIR/$SCENARIO_STAND.env"
}

api() { # METHOD PATH EXPECTED_STATUS [curl options]
  local method="$1" path="$2" expected="$3" token url status code
  token="$(sed -n 's/^KUMONREN_TOKEN=//p' "$SCENARIO_DIR/$SCENARIO_STAND.env")"
  url="$(hub_url)"
  shift 3
  if status="$(curl --disable --silent --max-time 20 --request "$method" \
    -H @<(printf 'Authorization: Bearer %s\n' "$token") \
    -o "$SCENARIO_DIR/api-body" -w '%{http_code}' \
    "$url/api/v1/sessions/$session_id/files$path" "$@")"; then
    [ "$status" = "$expected" ] ||
      fail "stand $SCENARIO_STAND: $method files returned HTTP $status, expected $expected"
  else
    code=$?
    fail "stand $SCENARIO_STAND: $method files failed (curl $code, HTTP ${status:-000})"
  fi
}
attach() {
  local bytes id
  bytes="$(wc -c <"$1")"
  api POST '?name=fixture.bin' 200 -H 'content-type: application/octet-stream' --data-binary "@$1"
  if ! id="$(jq -ers --argjson bytes "$bytes" '
    select(length == 1) | .[0] | select(type == "object")
    | select(.name == "fixture.bin" and .bytes == $bytes and has("turn_id") and .turn_id == null)
    | .id | strings | select(length == 32 and test("^[0-9a-f]{32}$"))' \
    "$SCENARIO_DIR/api-body" 2>/dev/null)"; then
    fail "stand $SCENARIO_STAND: POST files returned HTTP 200 with invalid attachment JSON ($(wc -c <"$SCENARIO_DIR/api-body") bytes)"
  fi
  printf '%s\n' "$id"
}
object_name() { database_answer "select object from files.file where session_id = '$session_id' and file_id = '$1'"; }
assert_read() {
  api GET "/$1" 200
  cmp "$2" "$SCENARIO_DIR/api-body" || fail "stand $SCENARIO_STAND: attachment bytes differ"
}
assert_s3() { s3 "$bucket/$1" | cmp "$2" -; }
check_missing() {
  local status
  status="$(curl --disable -sS --max-time 20 --config "$SCENARIO_DIR/s3.curl" \
    -o /dev/null -w '%{http_code}' "$bucket/$1")"
  [ "$status" = 404 ] || fail "expected S3 to return 404 for $1, got $status"
}
backup() {
  local directory="$SCENARIO_DIR/backup-$SCENARIO_STAND"
  KUMONREN_BACKUP_DIR="$directory" KUMONREN_BACKUP_KEEP=1 "$SCENARIO_DIR/backup/backup.sh" full
  backups=("$directory"/*Z)
  [ "${#backups[@]}" = 1 ] && [ -f "${backups[0]}/manifest" ] || fail "backup was not completed"
}
restore() { "$SCENARIO_DIR/backup/restore.sh" "$1" --without-rights; }

printf '== Prepare the Garage fixture from deploy/kind/garage.yaml\n'
manifest="$root/deploy/kind/garage.yaml"
image="$(yq -er 'select(.kind == "Deployment") | .spec.template.spec.containers[] | select(.name == "garage") | .image' "$manifest")"
yq -er 'select(.kind == "ConfigMap") | .data["garage.toml"]' "$manifest" >"$SCENARIO_DIR/garage.toml"
if [ -n "$SCENARIO_KIND_NAME" ]; then
  [[ "$SCENARIO_KIND_NAME" =~ ^[a-z0-9][a-z0-9-]*$ ]] || fail 'invalid kind cluster name'
  [ -n "${KUBECONFIG:-}" ] || fail 'set KUBECONFIG to the disposable cluster kubeconfig'
  [ "$(kubectl config current-context)" = "kind-$SCENARIO_KIND_NAME" ] ||
    fail 'the kubeconfig current context must be the named kind cluster'
  kube rollout status deployment/garage --timeout=30s
  [ "$(kube get deployment garage -o jsonpath='{.spec.template.spec.containers[?(@.name=="garage")].image}')" = "$image" ] ||
    fail 'the kind Garage deployment does not match the pinned image'
  [ "$(kube get configmap garage -o jsonpath='{.data.garage\.toml}')" = "$(cat "$SCENARIO_DIR/garage.toml")" ] ||
    fail 'the kind Garage configuration differs from the manifest'
  port="$(kube get service garage-acceptance -o json | jq -er '
    select(.spec.type == "NodePort" and .spec.selector.app == "garage")
    | .spec.ports[] | select(.port == 3900) | .nodePort')"
  node="$(kube get node "$SCENARIO_KIND_NAME-control-plane" -o json |
    jq -er '.status.addresses[] | select(.type == "InternalIP" and (.address | contains(":") | not)) | .address')"
  SCENARIO_GARAGE="http://$node:$port"
  SCENARIO_HUB_GARAGE="$SCENARIO_GARAGE"
  export NO_PROXY="$NO_PROXY,$node" no_proxy="$no_proxy,$node"
  if [ "$SCENARIO_NATIVE" != 1 ]; then docker network inspect kind >/dev/null; fi
fi
if [ "$SCENARIO_NATIVE" != 1 ]; then
  docker network create "$SCENARIO_PROJECT" >/dev/null
fi
if [ -z "$SCENARIO_KIND_NAME" ]; then
  chmod 644 "$SCENARIO_DIR/garage.toml"
  GARAGE_RPC_SECRET="$(secret)" docker run -d --name "$SCENARIO_PROJECT-garage" \
    --network "$SCENARIO_PROJECT" --network-alias garage --publish 127.0.0.1::3900 \
    --env GARAGE_RPC_SECRET --volume "$SCENARIO_DIR/garage.toml:/etc/garage.toml:ro" \
    --entrypoint /garage "$image" server --single-node >/dev/null
  for _ in {1..30}; do
    if garage status >/dev/null 2>&1; then break; fi
    sleep 1
  done
  garage status >/dev/null
  SCENARIO_GARAGE="http://$(docker port "$SCENARIO_PROJECT-garage" 3900/tcp)"
  SCENARIO_HUB_GARAGE=http://garage:3900
fi
garage bucket create "$bucket_name" >/dev/null
bucket_created=yes
credentials="$(garage key create "$bucket_name")"
fixture_key="$bucket_name"
access_key="$(awk '/^Key ID:/ {print $NF}' <<<"$credentials")"
secret_key="$(awk '/^Secret key:/ {print $NF}' <<<"$credentials")"
[ -n "$access_key" ] && [ -n "$secret_key" ] || fail 'Garage did not print the fixture credentials'
garage bucket allow --read --write "$bucket_name" --key "$fixture_key" >/dev/null
bucket="$SCENARIO_GARAGE/$bucket_name"
printf 'aws-sigv4 = "aws:amz:garage:s3"\nuser = "%s:%s"\n' "$access_key" "$secret_key" >"$SCENARIO_DIR/s3.curl"

pg_password="$(secret)"
database=database:5432
if [ "$SCENARIO_NATIVE" = 1 ]; then
  printf '== Build the hub shipment and start a disposable PostgreSQL pod\n'
  db_image="$(yq -er 'select(.kind == "Deployment") | .spec.template.spec.containers[0].image' "$root/deploy/kind/postgres.yaml")"
  jq -n --arg name "$SCENARIO_PROJECT-db" --arg image "$db_image" '
    {apiVersion:"v1", kind:"Pod", metadata:{name:$name}, spec:{
      automountServiceAccountToken:false, restartPolicy:"Never",
      containers:[{name:"postgres", image:$image,
        env:[{name:"POSTGRES_USER",value:"kumonren"},{name:"POSTGRES_PASSWORD",value:input}],
        readinessProbe:{exec:{command:["pg_isready","-h","127.0.0.1","-U","kumonren"]}}}]}}' \
    < <(printf '"%s"\n' "$pg_password") | kube create -f - >/dev/null
  db_created=yes
  kube wait --for=condition=Ready "pod/$SCENARIO_PROJECT-db" --timeout=90s
  kube port-forward --address 127.0.0.1 "pod/$SCENARIO_PROJECT-db" :5432 >"$SCENARIO_DIR/forward.log" 2>&1 &
  forward=$!
  for _ in {1..30}; do
    port="$(sed -nE 's/^Forwarding from 127\.0\.0\.1:([0-9]+) -> 5432$/\1/p' "$SCENARIO_DIR/forward.log")"
    [ -z "$port" ] || break
    kill -0 "$forward" 2>/dev/null || fail 'PostgreSQL port forwarding failed'
    sleep 1
  done
  [ -n "$port" ] || fail 'PostgreSQL port forwarding did not start'
  database="127.0.0.1:$port"
  if [ -z "${SCENARIO_HUB_SHIPMENT:-}" ]; then
    (cd "$root/apps/hub" && gleam export erlang-shipment)
    SCENARIO_HUB_SHIPMENT="$root/apps/hub/build/erlang-shipment"
  fi
  [ -x "$SCENARIO_HUB_SHIPMENT/entrypoint.sh" ] || fail 'expected a Gleam hub shipment'
  export SCENARIO_HUB_SHIPMENT
else
  printf '== Build the production hub and migrations and start PostgreSQL\n'
  hex=()
  [ -z "${HEXPM_READ_API_KEY:-}" ] || hex=(--secret 'id=HEXPM_READ_API_KEY,env=HEXPM_READ_API_KEY')
  docker build "${hex[@]}" --build-arg APP=hub -f "$root/deploy/app.Dockerfile" -t "$SCENARIO_PROJECT:hub" "$root"
  docker build -f "$root/deploy/migrate.Dockerfile" -t "$SCENARIO_PROJECT:migrate" "$root"
  POSTGRES_PASSWORD="$pg_password" docker run -d --name "$SCENARIO_PROJECT-db" --network "$SCENARIO_PROJECT" \
    --network-alias database -e POSTGRES_USER=kumonren -e POSTGRES_PASSWORD postgres:18-alpine >/dev/null
fi
for _ in {1..60}; do
  if postgres pg_isready -h 127.0.0.1 -U kumonren -q; then break; fi
  sleep 1
done
postgres pg_isready -h 127.0.0.1 -U kumonren -q || fail 'Postgres did not start'

# The adapter only connects to fixture services. Both scripts and their object
# logic are copied verbatim; none of the actual deployment adapters is run.
cp -R "$root/deploy/backup" "$SCENARIO_DIR/backup"
cp "$here/adapter.sh" "$SCENARIO_DIR/backup/compose.sh"
export KUMONREN_PLATFORM=compose
for stand in a b; do
  cat >"$SCENARIO_DIR/$stand.base" <<EOF
DATABASE_URL=postgres://kumonren:$pg_password@$database/$stand
KUMONREN_TOKEN=$(secret)
KUMONREN_ENGINE_TOKEN=$(secret)
KUMONREN_TURN_KEY=$(secret)
KUMONREN_LAUNCHER_URL=http://127.0.0.1:1
LAUNCHER_TOKEN=$(secret)
KUMONREN_MODEL=prefix-fixture
KUMONREN_MODEL_PROFILE=guided
KUMONREN_PRICE_VERSION=prefix-fixture
KUMONREN_INPUT_PRICE=100
KUMONREN_OUTPUT_PRICE=100
KUMONREN_MAX_OUTPUT_TOKENS=4000
KUMONREN_CONTEXT_TOKENS=128000
KUMONREN_MODEL_URL=http://127.0.0.1:1/v1
KUMONREN_MODEL_KEY=none
KUMONREN_MODEL_TIMEOUT_SECONDS=60
KUMONREN_BUDGET_MICRO=1000000
KUMONREN_TURN_LIMIT_MICRO=1000000
KUMONREN_TURN_REQUEST_LIMIT=20
KUMONREN_S3_URL=$SCENARIO_HUB_GARAGE
KUMONREN_S3_REGION=garage
KUMONREN_S3_BUCKET=$bucket_name
KUMONREN_S3_ACCESS_KEY=$access_key
KUMONREN_S3_SECRET_KEY=$secret_key
EOF
done

wait_for_copy() {
  local state
  for _ in {1..60}; do
    state="$(database_answer "select state from jobs.oban_jobs where queue = 'maintenance_copy_objects' order by id desc limit 1")"
    [ "$state" != completed ] || return 0
    [ "$state" != discarded ] || break
    sleep 1
  done
  fail 'the maintenance copy did not complete'
}

reset_maintenance() {
  # Wait for PostgreSQL to release the old hub's session lock after shutdown.
  postgres psql -U kumonren -Xq -v ON_ERROR_STOP=1 -d "$SCENARIO_STAND" >/dev/null <<SQL
begin;
set local statement_timeout = '10s';
select pg_advisory_lock(170219, 74);
select set_config('application_name', 'kumonren:' || jobs.campaign(), true);
delete from jobs.oban_jobs where queue = 'maintenance_$1';
commit;
SQL
}

move_a() { # NEW OLD; the destination object must not already be present
  stop_rest
  configure a "$1" "$2"
  local target="${1:+$1/}$object_a" source="${2:+$2/}$object_a"
  check_missing "$target"
  reset_maintenance copy_objects
  start_rest
  wait_for_copy
  assert_s3 "$target" "$SCENARIO_DIR/keep-a"
  assert_s3 "$source" "$SCENARIO_DIR/keep-a"
  assert_read "$file_a" "$SCENARIO_DIR/keep-a"
}

printf '== Migrate root to prefix and prefix back to root on the same connection\n'
printf 'file from a\x00\xff\n' >"$SCENARIO_DIR/keep-a"
printf 'file from b\x00\xfe\n' >"$SCENARIO_DIR/keep-b"
printf 'to be swept\x00\x01\n' >"$SCENARIO_DIR/stray"
configure a ''
start_database
migrate
start_rest
file_a="$(attach "$SCENARIO_DIR/keep-a")"
object_a="$(object_name "$file_a")"
assert_s3 "$object_a" "$SCENARIO_DIR/keep-a"
printf '== Seed 1001 foreign root keys before every managed root name\n'
for i in {0000..1000}; do printf -- '-foreign-%s\n' "$i"; done | seed_foreign
move_a "$a" ''
s3 -X DELETE "$bucket/$object_a" -o /dev/null
move_a '' "$a"
stop_rest
s3 -X DELETE "$bucket/$object_a" -o /dev/null
check_missing "$object_a"

printf '== Seed 1001 distinct CommonPrefixes before the managed keys of %s/\n' "$a"
{
  for i in {0000..1000}; do printf '%s/0-%s/foreign\n' "$a" "$i"; done
  # Root startup legitimately writes this exact probe name, so seed it only now.
  printf '%s\n' kumonren-check "$a" "$a/0" "$b/not-a-managed-name" \
    kumonren/neighbor/foreign "$restored_a" "$restored_a-old/neighbor" "$occupied/deeper/foreign"
} | seed_foreign

printf '== Write and read files on two installations of the same bucket\n'
configure a "$a"
start_rest
# No scoped startup probe may touch the root probe name.
printf '%s\n' kumonren-check | foreign check
assert_read "$file_a" "$SCENARIO_DIR/keep-a"
file_stray="$(attach "$SCENARIO_DIR/stray")"
stray="$(object_name "$file_stray")"
assert_s3 "$a/$stray" "$SCENARIO_DIR/stray"

configure b "$b"
start_database
migrate
start_rest
file_b="$(attach "$SCENARIO_DIR/keep-b")"
object_b="$(object_name "$file_b")"
assert_read "$file_b" "$SCENARIO_DIR/keep-b"
assert_s3 "$b/$object_b" "$SCENARIO_DIR/keep-b"
# Confusable names must not be interpreted as A's direct object on another path.
printf '%s\n' "$stray" "$b/$stray" "$a/0/$stray" | seed_foreign

printf '== Sweep one dropped attachment without changing the other keys\n'
configure a "$a"
api DELETE "/$file_stray" 204
# Age just this dropped object. Restart so the normal maintenance worker runs
# the job now, rather than waiting until the next hour.
stop_rest
database_answer "update objects.stray set since = now() - interval '2 days' where name = '$stray' and state = 'dropped'"
reset_maintenance stray_objects
start_rest
for _ in {1..60}; do
  [ "$(database_answer "select count(*) from objects.stray where name = '$stray'")" = 0 ] && break
  sleep 1
done
check_missing "$a/$stray"
assert_read "$file_a" "$SCENARIO_DIR/keep-a"

printf '== Back up A via its old prefix and B via its current prefix\n'
stop_rest
configure a "$moved" "$a"
check_missing "$moved/$object_a"
backup
backup_a="${backups[0]}"
printf '%s\n' "$object_a" | cmp "$backup_a/objects.txt" -
cmp "$backup_a/objects/$object_a" "$SCENARIO_DIR/keep-a"
configure b "$b"
backup
backup_b="${backups[0]}"
printf '%s\n' "$object_b" | cmp "$backup_b/objects.txt" -
cmp "$backup_b/objects/$object_b" "$SCENARIO_DIR/keep-b"

printf '== Copy the old scope past the mostly foreign first page\n'
SCENARIO_STAND=a
move_a "$moved" "$a"
foreign list "$moved/" >"$SCENARIO_DIR/moved.txt"
printf '%s\n' "$moved/$object_a" | diff - "$SCENARIO_DIR/moved.txt"

printf '== Drop the fixture databases and only the known managed S3 objects\n'
for stand in a b; do
  SCENARIO_STAND="$stand"
  stop_rest
  postgres dropdb -U kumonren "$stand"
done
for key in "$a/$object_a" "$moved/$object_a" "$b/$object_b"; do
  s3 -X DELETE "$bucket/$key" -o /dev/null
  check_missing "$key"
done

printf '== Reject a target containing only a deeper foreign key\n'
configure a "$occupied"
if restore "$backup_a" >"$SCENARIO_DIR/refused" 2>&1; then fail 'restore accepted a nonempty prefix'; fi
cat "$SCENARIO_DIR/refused"
grep -q 'holds objects already' "$SCENARIO_DIR/refused" || fail 'restore did not refuse the occupied prefix'
check_missing "$occupied/$object_a"
postgres dropdb -U kumonren a

printf '== Restore both databases and their objects into empty prefixes\n'
configure a "$restored_a"
restore "$backup_a"
assert_read "$file_a" "$SCENARIO_DIR/keep-a"
assert_s3 "$restored_a/$object_a" "$SCENARIO_DIR/keep-a"
configure b "$restored_b"
restore "$backup_b"
assert_read "$file_b" "$SCENARIO_DIR/keep-b"
assert_s3 "$restored_b/$object_b" "$SCENARIO_DIR/keep-b"

printf '== Verify all foreign bytes and the final inventory\n'
foreign check <"$SCENARIO_DIR/foreign.txt"
foreign list | sort >"$SCENARIO_DIR/actual.txt"
{ cat "$SCENARIO_DIR/foreign.txt"; printf '%s\n' "$restored_a/$object_a" "$restored_b/$object_b"; } |
  sort | diff - "$SCENARIO_DIR/actual.txt"
echo 'Garage shared S3 prefixes: ok'
