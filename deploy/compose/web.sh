#!/bin/sh
# Lets agents search the web and read pages, or takes it away again, after up.sh.
# `exa` searches through Exa, as a new installation does. `on` searches through
# SearXNG here: run it once more after a restore or `docker compose down`.
# The search engines are in web/searxng.yml. For another search service publish
# the text of its MCP server in the place of web/server.json.
set -eu
cd "$(dirname "$0")"
. ./secrets.sh
server() { docker compose exec -T hub /app/entrypoint.sh run server "$@"; }
case "${1:-}" in
  exa)
    record_web_search_choice kept
    warn_about_exa
    server publish local company web /dev/stdin < web/exa.json
    server on local company web
    docker compose stop web-search searxng web-egress
    ;;
  on)
    record_web_search_choice kept
    add_secrets
    # Again also when they run: they read their files only at the start.
    docker compose up --detach --wait --force-recreate web-search searxng web-egress
    server publish local company web /dev/stdin < web/server.json
    server on local company web
    ;;
  off)
    record_web_search_choice off
    server off local company web
    docker compose stop web-search searxng web-egress
    ;;
  *)
    echo "use: $0 exa|on|off" >&2
    exit 2
    ;;
esac
