#!/bin/sh
# Explicit promotion for ha.yaml. Needs jq. No concurrent Compose operations.
# --proof is for a disposable scenario only: kill both hubs and crash PostgreSQL.
set -eu
cd "$(dirname "$0")"
. ./ha/roles.sh
fail() { echo "$1" >&2; exit 1; }
case "$*" in
  '') proof=no ;;
  --proof)
    case "${COMPOSE_PROJECT_NAME:-}" in
      kumonren-ha-?*-drill) proof=yes ;;
      *) fail 'proof needs a disposable kumonren-ha-*-drill project' ;;
    esac
    : "${COMPOSE_FILE:?}" "${COMPOSE_ENV_FILES:?}"
    [ ! -s "$COMPOSE_ENV_FILES" ] || fail 'proof needs an empty env file'
    ;;
  *) fail 'usage: ha-failover.sh [--proof]' ;;
esac
env_file=${COMPOSE_ENV_FILES:-.env}
[ -f "$env_file" ] && [ ! -L "$env_file" ] || fail 'need one local Compose env file'
[ -z "${HA_PRIMARY_VOLUME+x}${HA_STANDBY_VOLUME+x}" ] || fail 'unset both HA volume variables'

sql() {
  docker compose exec -T "$1" psql -XAtq -v ON_ERROR_STOP=1 -U kumonren -c "$2"
}
require() {
  [ "$(sql "$1" "select $2")" = t ] || fail "$1: expected $2"
}

if [ "$proof" = yes ]; then
  docker compose kill hub-a hub-b
fi
pair=$(roles)
case "$pair" in
  'pg-a pg-b' | 'pg-b pg-a') ;;
  *) fail 'not the two volumes of ha.yaml' ;;
esac
require postgres-standby 'pg_is_in_recovery() and not pg_is_wal_replay_paused()
  and pg_last_wal_receive_lsn() is not null'
docker compose stop hub hub-a hub-b
if [ "$proof" = yes ]; then
  docker compose exec -T postgres-standby sh /ha/synchronous.sh
  sql postgres 'create table public.ha_probe as select 1 as id'
  docker compose kill postgres
fi

# Fence before promotion, including after a daemon restart. Keep the old data
# for inspection but make it impossible to boot it with the original .env.
docker compose rm --stop --force postgres
docker compose run --rm --no-deps -T --entrypoint sh postgres -ec '
  test -s "$PGDATA/PG_VERSION"
  test ! -f "$PGDATA/standby.signal"
  touch "$PGDATA.fenced"
  mv "$PGDATA" "$PGDATA.retired-$(date +%s)"'
require postgres-standby 'pg_promote(true, 30)'
require postgres-standby 'not pg_is_in_recovery()'
if [ "$proof" = yes ]; then
  require postgres-standby '(select id from public.ha_probe) = 1'
fi

# No clients can write during the rebuild. Keep remote_apply on throughout;
# start the direct endpoint on the promoted volume and clone from it.
docker compose rm --stop --force postgres-standby
swap_roles "${pair% *}" "${pair#* }"
[ "$(roles)" = "${pair#* } ${pair% *}" ] || fail 'volume roles did not switch'
docker compose up --detach --no-deps --wait postgres
docker compose up --detach --no-deps --wait postgres-standby
docker compose exec -T postgres-standby sh /ha/synchronous.sh
if [ "$proof" = yes ]; then
  sql postgres 'insert into public.ha_probe values (2)'
  require postgres-standby 'pg_is_in_recovery() and (select sum(id) from public.ha_probe) = 3'
  sql postgres 'drop table public.ha_probe'
fi
docker compose up --detach --no-deps --wait hub-a hub-b hub
echo 'Promoted and rebuilt: postgres writable, postgres-standby synchronous, hub serving.'
