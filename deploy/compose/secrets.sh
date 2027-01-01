# shellcheck shell=sh
# The .env of this installation in the current directory. up.sh sources it, and
# so does deploy/backup/compose.sh, which gives a restored installation new
# secrets, and sets env_file when another file holds the settings.
own_secrets="POSTGRES_PASSWORD KUMONREN_TOKEN LAUNCHER_TOKEN KUMONREN_ENGINE_TOKEN KUMONREN_TURN_KEY
  KUMONREN_MCP_SESSION_KEY KUMONREN_GARAGE_KEY SEARXNG_SECRET KUMONREN_WEBHOOK_SECRET
  KUMONREN_LITELLM_KEY"
# Where a new installation lets its sandboxes go: code and packages.
code_hosts="github.com,api.github.com,codeload.github.com,raw.githubusercontent.com,objects.githubusercontent.com,release-assets.githubusercontent.com,gitlab.com"
code_hosts="$code_hosts,pypi.org,files.pythonhosted.org,registry.npmjs.org,crates.io,index.crates.io,static.crates.io,proxy.golang.org,sum.golang.org"
code_hosts="$code_hosts,repo.hex.pm,builds.hex.pm,rubygems.org,repo.maven.apache.org,repo1.maven.org"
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

# Only the single, literal installer marker gives permission to try setup.
web_search_pending() {
  [ -f .env ] || return 0
  awk '/^[[:space:]]*(export[[:space:]]+)?KUMONREN_WEB_SEARCH[[:space:]]*=/ {
    count++
    line = $0
  }
  END { if (count == 1 && line == "KUMONREN_WEB_SEARCH=pending") print "pending" }' .env
}

write_web_search_marker() ( # initial|replace CHOICE
  web_tmp=$(mktemp .env.web.XXXXXX) || return 1
  trap 'rm -f -- "$web_tmp"' EXIT
  if [ "$1" = initial ]; then
    printf 'KUMONREN_WEB_SEARCH=%s\n' "$2" >"$web_tmp" || return 1
  else
    sed "s/^KUMONREN_WEB_SEARCH=pending$/KUMONREN_WEB_SEARCH=$2/" .env >"$web_tmp" || return 1
  fi
  mv -fT -- "$web_tmp" .env || return 1
)

record_web_search_choice() {
  web_pending=$(web_search_pending) || return 1
  [ "$web_pending" != pending ] || write_web_search_marker replace "$1"
}

# An interrupted installer may have saved only its initial web choice.
# Any other content keeps existing-install defaults.
env_needs_install_defaults() {
  [ ! -s .env ] || awk '
    NR == 1 { marker = ($0 ~ /^KUMONREN_WEB_SEARCH=(off|pending)$/) }
    NR > 1 { exit }
    END { exit !(NR == 1 && marker) }
  ' .env
}

prepare_web_search() {
  if [ ! -s .env ]; then
    if [ "${KUMONREN_WEB_SEARCH:-}" = off ]; then
      write_web_search_marker initial off
    else
      write_web_search_marker initial pending
    fi
  elif [ "${KUMONREN_WEB_SEARCH:-}" = off ]; then
    record_web_search_choice off
  fi
}

warn_about_exa() {
  printf '%s\n' 'Web search: search queries and requested page URLs are sent to Exa, a third party.' >&2
}

# `server list` only prints routes in use. The management API includes disabled
# servers. Only an explicitly empty company catalog permits an automatic publish.
web_search_catalog() (
  # Expand the hub's token inside the container, not on the host.
  # shellcheck disable=SC2016
  catalog=$("$@" exec -T hub sh -c '
    wget -q -T 5 -Y off -O - --header "Authorization: Bearer $KUMONREN_TOKEN" \
      http://127.0.0.1:4000/api/v1/mcp-servers
  ' </dev/null) || return 1
  case "$catalog" in
    '{'*'"configured":true'*'}') ;;
    *) return 1 ;;
  esac
  case "$catalog" in
    *'"servers":[]'*) printf '%s\n' empty ;;
    *'"servers":['*) printf '%s\n' occupied ;;
    *) return 1 ;;
  esac
)

configure_web_search() ( # EXA_FILE COMPOSE [ARGUMENT...]
  web_pending=$(web_search_pending) || {
    echo "Web search setup: could not read the installer marker; no changes attempted." >&2
    return 1
  }
  [ "$web_pending" = pending ] || return 0
  search=$1
  shift
  case "$(web_search_catalog "$@")" in
    empty) ;;
    occupied)
      if ! record_web_search_choice kept; then
        echo "Web search setup: could not record the existing catalog choice; no hub changes attempted." >&2
        return 1
      fi
      echo "Web search setup: existing MCP configuration left unchanged."
      return 0
      ;;
    *)
      echo "Web search setup: could not read the hub catalog; no changes attempted." >&2
      return 1
      ;;
  esac

  # A new entry is enabled by publish itself. Never issue a separate `on`:
  # publishing preserves the switch if someone configured the name meanwhile.
  warn_about_exa || return 1
  if ! "$@" exec -T hub /app/entrypoint.sh run server publish local company web /dev/stdin \
      <"$search" >/dev/null; then
    if [ "$(web_search_catalog "$@")" = empty ]; then
      echo "Exa setup failed; the hub has no company MCP servers. You can rerun the installer." >&2
    else
      echo "Exa setup did not complete; it may already be configured. Check the hub's MCP servers." >&2
    fi
    return 1
  fi
  if ! record_web_search_choice exa; then
    echo "Web search setup: published to the hub, but could not record completion; check the hub's MCP servers." >&2
    return 1
  fi
  echo "Exa configured in the hub; upstream availability was not checked."
)
