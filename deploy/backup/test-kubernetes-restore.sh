#!/bin/bash
# Offline: render the actual upgrade with Helm, using yq v4 instead of cluster discovery.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
KUMONREN_CONTEXT=offline KUMONREN_NAMESPACE=offline KUMONREN_RELEASE=restore
# shellcheck source=deploy/backup/kubernetes.sh
. "$here/kubernetes.sh"
KUMONREN_VALUES="$(mktemp)"
trap 'close_platform; rm -f "$KUMONREN_VALUES"' EXIT

kube() {
  case "$1" in
    version) echo '{"serverVersion":{"gitVersion":"v1.32.0"}}' ;;
    create) yq -o=json '.' - ;;
    *) return 2 ;;
  esac
}

helm_cmd() {
  local wait=no arg
  local -a args=()
  case "$1" in
    template) helm "$@"; return ;;
    upgrade) shift ;;
    *) return 2 ;;
  esac
  for arg in "$@"; do
    case "$arg" in
      --reset-values) ;;
      --wait) wait=yes ;;
      *) args+=("$arg") ;;
    esac
  done
  requested="$(helm template "${args[@]}" --kube-version 1.32.0 --show-only templates/hub.yaml |
    yq 'select(.kind == "Deployment") | .spec.replicas' -)" || return 2
  if [ "$wait" = yes ] && [ "$requested" -gt "$ready" ]; then
    echo "Helm timeout: $ready ready, $requested requested" >&2
    return 1
  fi
}

printf 'hub:\n  replicas: 2\n' >"$KUMONREN_VALUES"
ready=2
start_rest
[ "$requested" = 2 ]
ready=1
status=0
start_rest 2>"$tunnel_log" || status=$?
[ "$status" = 1 ] || { echo "expected a timeout with one of two hubs, got $status" >&2; exit 1; }
printf 'hub: {replicas: 0}\nengine: {replicas: 0}\n' >"$KUMONREN_VALUES"
start_rest
[ "$requested" = 0 ]

# No client of the database runs without its address: it would use its defaults.
clients="$(mktemp -d)"
trap 'close_platform; rm -rf "$clients"; rm -f "$KUMONREN_VALUES"' EXIT
for client in psql pg_dump pg_restore; do
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" "$PGPASSWORD" >"%s/ran"\n' "$clients" >"$clients/$client"
  chmod +x "$clients/$client"
done
: >"$clients/empty"
# The shell of the image knows `\x`, as Bash does, but not every `sh`.
ln -s "$(command -v bash)" "$clients/sh"
# The pod: what follows `--` runs here, with the clients above.
kube() {
  while [ "$1" != -- ]; do shift; done
  shift
  env -u DATABASE_URL PATH="$clients:$PATH" DATABASE_URL_FILE="$address_file" "$@"
}
database_pod=database
for address_file in "$clients/missing" "$clients/empty"; do
  for command in dump_database load_database 'database_answer select'; do
    # shellcheck disable=SC2086 # the second word is the argument
    if $command 2>/dev/null </dev/null; then
      echo "$command ran without an address" >&2
      exit 1
    fi
  done
done
[ ! -e "$clients/ran" ] || { echo 'a client ran without an address' >&2; exit 1; }
address_file="$clients/address"
# The password is not in the arguments, which others on the node may read.
while IFS='|' read -r given shown password; do
  printf '%s\n' "$given" >"$address_file"
  for command in dump_database load_database 'database_answer select'; do
    rm -f "$clients/ran"
    # shellcheck disable=SC2086 # the second word is the argument
    PGPASSWORD='' $command </dev/null
    [[ " $(sed -n 1p "$clients/ran") " == *" $shown "* ]] && [ "$(sed -n 2p "$clients/ran")" = "$password" ] ||
      { echo "$command ran with: $(paste -sd ' ' "$clients/ran")" >&2; exit 1; }
  done
done <<'ADDRESSES'
postgres://db/kumonren|postgres://db/kumonren|
postgres://db:5432/kumonren?options=a@b|postgres://db:5432/kumonren?options=a@b|
postgres://me@db/kumonren|postgres://me@db/kumonren|
postgres://me:word@db:5432/kumonren?sslmode=require|postgres://me@db:5432/kumonren?sslmode=require|word
postgres://me:a%3Ab%40%25\c%2fd@db/kumonren|postgres://me@db/kumonren|a:b@%\c/d
ADDRESSES

# A token that stays in the secret store comes from the hub, live or restored, by
# the command that the hub has. One that is written out asks nobody.
kube() {
  case "$2" in
    deployment)
      printf '%s' '{"spec":{"template":{"spec":{"containers":[{"env":[{"name":"LAUNCHER_TOKEN",' \
        '"valueFrom":{"secretKeyRef":{"name":"restore"}}}]}]}}}}' ;;
    secret) printf '{"data":{"LAUNCHER_TOKEN":"%s"}}' "$(printf %s "$held" | base64 -w0)" ;;
    *) return 2 ;;
  esac
}
tunnel() { forwarded=http://127.0.0.1:1; }
hub_command() { [ "$*" = 'settings LAUNCHER_TOKEN' ] && echo "live $held"; }
hub_alone() { [ "$*" = 'settings LAUNCHER_TOKEN' ] && echo "restored $held"; }
held=vault:secret/data/kumonren/hub#launcher
open_launcher
[ "$LAUNCHER_TOKEN" = "live $held" ]
open_launcher hub_alone
[ "$LAUNCHER_TOKEN" = "restored $held" ]
held=written-out
hub_command() { return 1; }
open_launcher
[ "$LAUNCHER_TOKEN" = written-out ]
echo 'Kubernetes restore: ok'
