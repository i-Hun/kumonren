# shellcheck shell=sh
# The .env of this installation in the current directory. up.sh sources it, and
# so does deploy/backup/compose.sh, which gives a restored installation new
# secrets, and sets env_file when another file holds the settings.
own_secrets="POSTGRES_PASSWORD KUMONREN_TOKEN LAUNCHER_TOKEN KUMONREN_GATE_TOKEN KUMONREN_ENGINE_TOKEN KUMONREN_TURN_KEY
  KUMONREN_MCP_SESSION_KEY KUMONREN_GARAGE_KEY SEARXNG_SECRET KUMONREN_WEBHOOK_SECRET
  KUMONREN_LITELLM_KEY"
secret() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }
add() {
  grep -q "^$1=" "${env_file:-.env}" && return
  # An open last line would take the new one into its value.
  [ -z "$(tail -c 1 "${env_file:-.env}")" ] || echo >>"${env_file:-.env}"
  printf '%s=%s\n' "$1" "$2" >>"${env_file:-.env}"
}
# Keeps every value that is there already.
add_secrets() {
  (umask 077 && touch "${env_file:-.env}") || return
  chmod 600 "${env_file:-.env}" || return
  for name in $own_secrets; do
    add "$name" "$(secret)"
  done
}
# Release 0.2.0 ran sandboxes through a service that holds the Docker socket. It
# is in no file any more, so Compose leaves it running.
remove_earlier_services() { # PROJECT
  docker ps --all --quiet --filter "label=com.docker.compose.project=$1" \
    --filter label=com.docker.compose.service=openshell | xargs -r docker rm --force >/dev/null
}
