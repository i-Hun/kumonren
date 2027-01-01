#!/bin/sh
# Lets agents search the web and read pages, or takes it away again, after up.sh.
# `free` searches through the services that need no key, as a new installation
# does, `exa` through Exa alone. `on` searches through SearXNG here: run it once
# more after a restore or `docker compose down`.
# The search engines are in web/searxng.yml. For another search service publish
# the text of its MCP server in the place of web/server.json.
set -eu
cd "$(dirname "$0")"
. ./secrets.sh
server() { docker compose exec -T hub /app/entrypoint.sh run server "$@"; }
# Whoever chooses one search service sends nothing to the others. One that was
# never published cannot be switched off.
others_off() {
  for search in $other_searches; do
    server off local company "web-$search" >/dev/null 2>&1 || true
  done
}
stop_searxng() { docker compose stop web-search searxng web-egress; }
case "${1:-}" in
  free)
    switch_keyless_searches_on web docker compose
    stop_searxng
    ;;
  exa)
    switch_search_on web/exa.json web docker compose
    others_off
    stop_searxng
    ;;
  on)
    add_secrets
    # Again also when they run: they read their files only at the start.
    docker compose up --detach --wait --force-recreate web-search searxng web-egress
    server publish local company web /dev/stdin < web/server.json
    server on local company web
    others_off
    ;;
  off)
    server off local company web
    others_off
    stop_searxng
    ;;
  *)
    echo "use: $0 free|exa|on|off" >&2
    exit 2
    ;;
esac
