# shellcheck shell=sh
# The .env of this installation in the current directory. up.sh sources it, and
# so does deploy/backup/compose.sh, which gives a restored installation new
# secrets.
own_secrets="POSTGRES_PASSWORD KUMOREN_TOKEN LAUNCHER_TOKEN KUMOREN_ENGINE_TOKEN KUMOREN_TURN_KEY
  KUMOREN_MCP_SESSION_KEY KUMOREN_GARAGE_KEY SEARXNG_SECRET KUMOREN_WEBHOOK_SECRET"
secret() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }
add() { grep -q "^$1=" .env || printf '%s=%s\n' "$1" "$2" >> .env; }
# Keeps every value that is there already.
add_secrets() {
  touch .env
  chmod 600 .env
  for name in $own_secrets; do
    add "$name" "$(secret)"
  done
}
