#!/bin/sh
# Lets agents search the web and read pages, or takes it away again. After up.sh.
# The search engines are in web/searxng.yml. For another search service publish
# the text of its MCP server in the place of web/server.json.
set -eu
cd "$(dirname "$0")"
server() { docker compose exec -T hub /app/entrypoint.sh run server "$@"; }
case "${1:-}" in
  on)
    grep -q '^SEARXNG_SECRET=' .env ||
      printf 'SEARXNG_SECRET=%s\n' "$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')" >> .env
    # Again also when they run: they read their files only at the start.
    docker compose up --detach --wait --force-recreate web-search searxng web-egress
    server publish local company web /dev/stdin < web/server.json
    server on local company web
    ;;
  off)
    server off local company web
    docker compose stop web-search searxng web-egress
    ;;
  *)
    echo "use: $0 on|off" >&2
    exit 2
    ;;
esac
