#!/bin/sh
# Lets agents search the web and read pages, or takes it away again, after up.sh.
# `on` searches through SearXNG here: run it once more after a restore or
# `docker compose down`.
# The search engines are in web/searxng.yml. For another search service publish
# the text of its MCP server in the place of web/server.json.
set -eu
cd "$(dirname "$0")"
. ./secrets.sh
server() { docker compose exec -T hub /app/entrypoint.sh run server "$@"; }
case "${1:-}" in
  on)
    lock_web_search
    record_web_search_choice kept
    add_secrets
    # Again also when they run: they read their files only at the start.
    docker compose up --detach --wait --force-recreate web-search searxng web-egress
    server publish local company web /dev/stdin < web/server.json
    server on local company web
    manage_web_search_choice searxng
    ;;
  off)
    lock_web_search
    # Each step is tried, whether or not the one before it worked.
    failed=0
    manage_web_search_choice off || {
      echo "web.sh: could not save the choice in .env." >&2
      failed=1
    }
    server off local company web || {
      echo "web.sh: could not switch off the MCP server \`web\`: it may be missing, or the hub unavailable." >&2
      failed=1
    }
    docker compose stop web-search searxng web-egress || {
      echo "web.sh: could not stop the web search services." >&2
      failed=1
    }
    exit "$failed"
    ;;
  *)
    echo "use: $0 on|off" >&2
    exit 2
    ;;
esac
