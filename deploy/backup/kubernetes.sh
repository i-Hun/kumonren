# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154 # common.sh sets and reads the shared names
# The adapter for deploy/helm/kumonren, sourced by common.sh, which says what each
# function does. Needs kubectl, Helm and jq. The database and the hub without a
# server are reached through pods that only wait. They are copies of the pods of
# the chart, so they have its images, Secret and placement.
: "${KUMONREN_CONTEXT:?a context of kubectl}" "${KUMONREN_NAMESPACE:?}" "${KUMONREN_RELEASE:?}"
chart="$here/../helm/kumonren"
database_pod="$KUMONREN_RELEASE-backup-database-$$"
hub_pod="$KUMONREN_RELEASE-backup-hub-$$"
pods=()
tunnels=()
tunnel_log="$(mktemp)"

kubectl_cmd=(kubectl --context "$KUMONREN_CONTEXT" --namespace "$KUMONREN_NAMESPACE")
kube() { "${kubectl_cmd[@]}" "$@"; }
helm_cmd() { helm --kube-context "$KUMONREN_CONTEXT" --namespace "$KUMONREN_NAMESPACE" "$@"; }

close_platform() {
  [ "${#tunnels[@]}" -eq 0 ] || kill "${tunnels[@]}" 2>/dev/null || true
  rm -f -- "$tunnel_log"
  [ "${#pods[@]}" -eq 0 ] ||
    kube delete pod --ignore-not-found --wait=false "${pods[@]}" >/dev/null
}

# Not in a pipe: the name has to stay in `pods`. The pod ends after four hours,
# should nobody delete it. A dump may need more memory than a migration.
# Init containers stay and run first. `kubectl wait` would not see that one failed.
waiting_pod() { # NAME WORKLOAD: a Deployment or a Job, as JSON
  local manifest phase
  manifest="$(jq --arg name "$1" '
    {apiVersion: "v1", kind: "Pod", metadata: {name: $name}, spec: (.spec.template.spec
      | .restartPolicy = "Never" | .activeDeadlineSeconds = 14400
      | .terminationGracePeriodSeconds = 1
      | .volumes += [{name: "handover", emptyDir: {}}]
      | .containers |= map(
          del(.args, .ports, .readinessProbe, .livenessProbe, .resources.limits)
          | .command = ["sleep", "infinity"]
          | .volumeMounts += [{name: "handover", mountPath: "/handover"}]))}' <<<"$2")"
  pods+=("$1")
  kube create -f - <<<"$manifest" >/dev/null
  for _ in {1..600}; do
    # One failed request must not end a restore.
    phase="$(kube get pod "$1" -o 'jsonpath={.status.phase}')" || phase=unknown
    case "$phase" in
      Running) return ;;
      Failed) break ;;
    esac
    sleep 1
  done
  kube logs "$1" --all-containers --prefix --tail=20 >&2 || true
  fail "the pod $1 does not start: $phase"
}

# The Job of the migrations has the database and its tools. YAML on stdin.
database_pod_of() {
  local job
  job="$(kube create --dry-run=client --validate=false -o json -f -)"
  waiting_pod "$database_pod" "$job"
}

in_database_pod() { kube exec --stdin "$database_pod" -- sh -c "$1"; }

# Not in a pipe: the process has to stay in `tunnels`. A refusal is an answer too.
tunnel() { # SERVICE PORT PATH: sets `forwarded`, its address on this computer
  local port
  # Here and not in the background, or the address of the last one is read again.
  : >"$tunnel_log"
  "${kubectl_cmd[@]}" port-forward "service/$1" ":$2" >>"$tunnel_log" 2>&1 &
  tunnels+=("$!")
  for _ in {1..30}; do
    port="$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9]*\) .*/\1/p' "$tunnel_log")"
    forwarded="http://127.0.0.1:$port"
    if [ -n "$port" ] &&
      [[ $(curl -sS -m 10 -o /dev/null -w '%{http_code}' "$forwarded$3") == [1-4]* ]]; then
      return
    fi
    sleep 1
  done
  fail "the service $1 does not answer: $(cat "$tunnel_log")"
}

# A host without a dot is a Service of this namespace.
reach_bucket() {
  if [[ $S3_URL =~ ^http://([a-z0-9-]+)(:([0-9]+))?$ ]] && [ "${BASH_REMATCH[1]}" != localhost ]; then
    tunnel "${BASH_REMATCH[1]}" "${BASH_REMATCH[3]:-80}" /
    S3_URL="$forwarded"
  fi
}

open_launcher() { # [hub_alone], when the hub does not run
  local deployment secret_name
  deployment="$(kube get deployment "$KUMONREN_RELEASE-launcher" --ignore-not-found -o json)"
  # launcher.enabled is off.
  [ -n "$deployment" ] || return 0
  secret_name="$(jq -er '.spec.template.spec.containers[0].env[]
    | select(.name == "LAUNCHER_TOKEN").valueFrom.secretKeyRef.name' <<<"$deployment")"
  LAUNCHER_TOKEN="$(kube get secret "$secret_name" -o json | jq -er '.data.LAUNCHER_TOKEN | @base64d')"
  # It stays in the secret store, and the hub has the same setting.
  [[ $LAUNCHER_TOKEN != vault:* ]] || LAUNCHER_TOKEN="$("${1:-hub_command}" settings LAUNCHER_TOKEN)"
  tunnel "$KUMONREN_RELEASE-launcher" 4100 /readyz
  LAUNCHER_URL="$forwarded"
}

in_sandbox() {
  local pod="sandbox-$1"
  shift
  kube exec --stdin "$pod" --container sandbox -- "$@"
}

check_dump() { in_database_pod 'pg_restore --file /dev/null'; }

# Backup

open_database() {
  local hooks hub
  hooks="$(helm_cmd get hooks "$KUMONREN_RELEASE")"
  if grep -q '^kind: Job$' <<<"$hooks"; then
    database_pod_of <<<"$hooks"
    return
  fi
  # With migrate.mode initContainer the same container is in the pod of the hub.
  hub="$(kube get deployment "$KUMONREN_RELEASE-hub" -o json | jq -e '
    [.spec.template.spec.initContainers[]? | select(.name == "migrate")] as $migrate
    | select($migrate != [])
    | .spec.template.spec |= (.containers = $migrate
      | .initContainers |= map(select(.name == "database-url")))')" ||
    fail "no migrations in the release $KUMONREN_RELEASE, neither a Job nor in the pod of the hub"
  waiting_pod "$database_pod" "$hub"
}

# The address of the database in its pod, which has it as a setting or in a file.
# Without one the client would use its own defaults, so nothing runs then.
# shellcheck disable=SC2016 # the pod knows the address
address='url="${DATABASE_URL:-}"
[ -n "$url" ] || url="$(cat "${DATABASE_URL_FILE:-}")" || exit 1
[ -n "$url" ] || { echo "the address of the database is empty" >&2; exit 1; }
'

# The index of the memory engine `postgres` is built again from the records.
dump_database() {
  in_database_pod "$address"'pg_dump -Fc --exclude-table-data=memory.vector "$url"' </dev/null
}

hub_command() {
  # With the name of the container, or kubectl tells cron which one it took.
  kube exec "deployment/$KUMONREN_RELEASE-hub" --container hub -- /app/entrypoint.sh run "$@" </dev/null
}

hub_shell() { kube exec "deployment/$KUMONREN_RELEASE-hub" --container hub -- sh -c "$1" </dev/null; }

# The values file and the Secret are kept by the operator.
copy_settings() { :; }

# Restore

check_clean() {
  local found name
  : "${KUMONREN_VALUES:?the values file of the chart}"
  shift
  found="$(helm_cmd list --all --short --filter "^$KUMONREN_RELEASE\$")"
  [ -z "$found" ] || fail "the release $found is installed already"
  for name in "$@"; do
    found="$(kube get "pod/sandbox-$name" "pvc/sandbox-$name" --ignore-not-found -o name)"
    [ -z "$found" ] || fail "there is a sandbox already: $found"
  done
}

# The operator has made the database, like the namespace and the Secret. The Job is
# only the source of a waiting pod, so its mode is right for every installation.
start_database() {
  local version job
  version="$(kube version -o json | jq -er .serverVersion.gitVersion)"
  job="$(helm_cmd template "$KUMONREN_RELEASE" "$chart" --values "$KUMONREN_VALUES" \
    --set migrate.mode=job --kube-version "$version" --show-only templates/migrate.yaml)"
  database_pod_of <<<"$job"
}

database_answer() {
  kube exec "$database_pod" -- sh -c "$address"'psql "$url" -XAtc "$1"' sh "$1" </dev/null
}

load_database() {
  in_database_pod "$address"'pg_restore -d "$url" --no-owner --no-acl --exit-on-error --single-transaction'
}

# With migrate.mode job Helm migrates before it installs. With initContainer the pod
# of mark_restored does, before its command. The launcher starts, the hub and the
# engine do not.
migrate() {
  helm_cmd install "$KUMONREN_RELEASE" "$chart" --values "$KUMONREN_VALUES" \
    --set hub.replicas=0 --set engine.replicas=0 --wait --timeout 10m >/dev/null
}

hub_alone() { kube exec "$hub_pod" -- /app/entrypoint.sh run "$@" </dev/null; }

# `kubectl exec` sometimes loses a short input when the command answers nothing: the
# file is empty and the exit code is 0. So the pod answers with the size it got.
hand_over_rights() { # FILE
  local got size
  size="$(wc -c <"$1")"
  for _ in {1..5}; do
    got="$(kube exec --stdin "$hub_pod" -- \
      sh -c 'cat >/handover/rights.tsv && wc -c </handover/rights.tsv' <"$1")"
    [ "$got" != "$size" ] || return 0
  done
  fail "the pod of the hub got $got of $size bytes of the rights file"
}

mark_restored() {
  local hub
  # Only the hub waits: the image of the gateway beside it has no `sleep`.
  hub="$(kube get deployment "$KUMONREN_RELEASE-hub" -o json |
    jq '.spec.template.spec.containers |= map(select(.name == "hub"))')"
  waiting_pod "$hub_pod" "$hub"
  if [ $# -eq 0 ]; then
    hub_alone restored --without-rights
  else
    hand_over_rights "$1"
    # It refuses a file that did not come whole.
    hub_alone restored /handover/rights.tsv
  fi
}

restored_shell() { kube exec "$hub_pod" -- sh -c "$1" </dev/null; }
restored_command() { hub_alone "$@"; }
start_launcher() { open_launcher hub_alone; }

start_rest() {
  # Only the elected hub becomes Ready. Keep an intentional zero, but leave
  # adding standbys to the operator after Helm has waited for the leader.
  local version replicas
  version="$(kube version -o json | jq -er .serverVersion.gitVersion)"
  replicas="$(helm_cmd template "$KUMONREN_RELEASE" "$chart" --values "$KUMONREN_VALUES" \
    --kube-version "$version" --show-only templates/hub.yaml |
    kube create --dry-run=client --validate=false -o json -f - |
    jq -ser 'map(select(.kind == "Deployment"))[0].spec.replicas | select(type == "number") | [., 1] | min')"
  helm_cmd upgrade "$KUMONREN_RELEASE" "$chart" --reset-values --values "$KUMONREN_VALUES" \
    --set hub.replicas="$replicas" --wait --timeout 10m >/dev/null
}
