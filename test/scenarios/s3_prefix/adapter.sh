# shellcheck shell=bash
# Backup adapter for the disposable stand of run.sh. No sandboxes or launcher
# are installed; files, rights, database, and bucket use the real hub and tools.

hub_run() {
  local network=(--network "$SCENARIO_PROJECT")
  if [ -n "$SCENARIO_KIND_NAME" ]; then network+=(--network kind); fi
  docker run "${network[@]}" --env-file "$SCENARIO_DIR/$SCENARIO_STAND.env" "$@"
}

native_exec() {
  local setting
  while IFS= read -r setting; do export "${setting?}"; done <"$SCENARIO_DIR/$SCENARIO_STAND.env"
  exec "$@"
}

hub_name() { printf '%s-%s\n' "$SCENARIO_PROJECT" "$SCENARIO_STAND"; }
postgres() {
  if [ "$SCENARIO_NATIVE" = 1 ]; then
    kubectl --context "kind-$SCENARIO_KIND_NAME" --namespace default \
      exec -i "$SCENARIO_PROJECT-db" -- "$@"
  else
    docker exec -i "$SCENARIO_PROJECT-db" "$@"
  fi
}
database_answer() { postgres psql -U kumonren -XAtq -v ON_ERROR_STOP=1 -d "$SCENARIO_STAND" -c "$1" </dev/null; }

open_database() { :; }
close_platform() { :; }
# LAUNCHER_URL stays empty (as set by common.sh).
open_launcher() { :; }
reach_bucket() {
  [ "$S3_URL" = "$SCENARIO_HUB_GARAGE" ] || fail "unexpected S3 endpoint in the fixture: $S3_URL"
  S3_URL="$SCENARIO_GARAGE"
}
dump_database() {
  postgres pg_dump -U kumonren -Fc --exclude-table-data=memory.vector "$SCENARIO_STAND" </dev/null
}
check_dump() { postgres pg_restore --file /dev/null; }
hub_command() {
  if [ "$SCENARIO_NATIVE" = 1 ]; then
    (native_exec "$SCENARIO_HUB_SHIPMENT/entrypoint.sh" run "$@") </dev/null
  else
    hub_run --rm "$SCENARIO_PROJECT:hub" "$@" </dev/null
  fi
}
hub_shell() {
  if [ "$SCENARIO_NATIVE" = 1 ]; then
    (native_exec /bin/sh -c "$1") </dev/null
  else
    hub_run --rm --entrypoint /bin/sh "$SCENARIO_PROJECT:hub" -c "$1" </dev/null
  fi
}
copy_settings() { : >"$1/config.env"; }

check_clean() {
  [ "$#" -eq 1 ] || fail "the fixture cannot restore sandbox disks"
  [ "$(postgres psql -U kumonren -XAtq -d postgres -c \
    "select exists (select from pg_database where datname = '$SCENARIO_STAND')" </dev/null)" = f ] ||
    fail "the fixture database already exists"
}
start_database() { postgres createdb -U kumonren "$SCENARIO_STAND" </dev/null; }
load_database() {
  postgres pg_restore -U kumonren -d "$SCENARIO_STAND" --no-owner --no-acl --exit-on-error --single-transaction
}
migrate() {
  if [ "$SCENARIO_NATIVE" = 1 ]; then
    (native_exec "$SCENARIO_ROOT/scripts/migrate.sh") </dev/null
  else
    hub_run --rm "$SCENARIO_PROJECT:migrate" </dev/null
  fi
}
mark_restored() { hub_command restored --without-rights; }
restored_shell() { hub_shell "$@"; }
restored_command() { hub_command "$@"; }
start_launcher() { open_launcher; }

hub_url() {
  local address
  if [ "$SCENARIO_NATIVE" = 1 ]; then
    address="127.0.0.1:$(cat "$SCENARIO_DIR/$SCENARIO_STAND.port")"
  else
    address="$(docker port "$(hub_name)" 4000/tcp)" || return 1
  fi
  printf 'http://%s\n' "$address"
}
start_rest() {
  local url port pid
  if [ "$SCENARIO_NATIVE" = 1 ]; then
    port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
    printf '%s\n' "$port" >"$SCENARIO_DIR/$SCENARIO_STAND.port"
    PORT="$port" BIND=127.0.0.1 native_exec \
      "$SCENARIO_HUB_SHIPMENT/entrypoint.sh" run </dev/null \
      >"$SCENARIO_DIR/$SCENARIO_STAND.log" 2>&1 &
    pid=$!
    printf '%s\n' "$pid" >"$SCENARIO_DIR/$SCENARIO_STAND.pid"
  else
    hub_run -d --name "$(hub_name)" --publish 127.0.0.1::4000 "$SCENARIO_PROJECT:hub" >/dev/null
  fi
  url="$(hub_url)"
  for _ in {1..60}; do
    if curl --disable -fsS --max-time 2 -o /dev/null "$url/healthz" 2>/dev/null; then return; fi
    if [ "$SCENARIO_NATIVE" = 1 ]; then
      kill -0 "$pid" 2>/dev/null || break
    else
      [ "$(docker inspect --format '{{.State.Running}}' "$(hub_name)" 2>/dev/null)" = true ] || break
    fi
    sleep 1
  done
  fail "$(hub_name) did not start"
}
stop_rest() {
  local file="$SCENARIO_DIR/$SCENARIO_STAND.pid" pid
  if [ "$SCENARIO_NATIVE" = 1 ]; then
    if [ -s "$file" ]; then
      pid="$(cat "$file")"
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      rm -f "$file"
    fi
  elif docker inspect "$(hub_name)" >/dev/null 2>&1; then
    docker rm -fv "$(hub_name)" >/dev/null
  fi
}
