# shellcheck shell=sh
# Sourced by ha-failover.sh. Check the effective mounts, not just the env file:
# a value from the shell takes precedence, and both volumes hold a database.
roles() {
  docker compose "$@" config --format json | jq -er '
    [.services["postgres", "postgres-standby"].volumes[]
     | select(.target == "/var/lib/postgresql").source] | join(" ")'
}

swap_roles() (
  next=$(mktemp "${env_file:?}.XXXXXXXX")
  trap 'rm -f "$next"' EXIT
  sed '/^HA_PRIMARY_VOLUME=/d; /^HA_STANDBY_VOLUME=/d' "$env_file" >"$next"
  printf '\nHA_PRIMARY_VOLUME=%s\nHA_STANDBY_VOLUME=%s\n' "$2" "$1" >>"$next"
  [ "$(roles --env-file "$next")" = "$2 $1" ] || exit 1
  mv "$next" "$env_file"
)
