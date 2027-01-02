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
# is in no file any more, so Compose leaves it running. Its sandboxes stop with
# it: nothing would end them later. Their files stay.
remove_earlier_services() { # PROJECT
  docker ps --all --quiet --filter "label=com.docker.compose.project=$1" \
    --filter label=com.docker.compose.service=openshell | xargs -r docker rm --force >/dev/null
  docker ps --quiet --filter label=openshell.ai/sandbox-namespace=kumonren |
    xargs -r docker stop --time 1 >/dev/null
}

# The proxy of the sandboxes refuses private addresses by itself. The public ones
# of this computer it cannot know, and the way to them passes no firewall
# outside. They may change, so every start notes them anew. An address that only a
# router in front has goes into SANDBOX_REFUSED.
note_own_addresses() {
  own_host=$(sed -n "s|^KUMONREN_PUBLIC_URL=[\"']\{0,1\}https\{0,1\}://\([^/:\"']*\).*|\1|p" \
    "${env_file:-.env}" | tail -n 1)
  own=$({
    ip -4 -o address show 2>/dev/null | awk '{ print $4 }'
    [ -z "$own_host" ] || getent ahostsv4 "$own_host" | awk '{ print $1 }'
    :
  } | awk -F '[./]' '
    $1 > 0 && $1 < 224 && $1 != 10 && $1 != 127 && $1 "." $2 != "192.168" &&
    $1 "." $2 != "169.254" && !($1 == 172 && $2 >= 16 && $2 < 32) &&
    !($1 == 100 && $2 >= 64 && $2 < 128) { print $1 "." $2 "." $3 "." $4 "/32" }
  ' | sort -u | paste -s -d , -)
  add SANDBOX_OWN_ADDRESSES "$own"
  ! grep -qxF "SANDBOX_OWN_ADDRESSES=$own" "${env_file:-.env}" || return 0
  (
    umask 077
    awk 'index($0, "SANDBOX_OWN_ADDRESSES=") != 1' "${env_file:-.env}" >"${env_file:-.env}.own" &&
      printf 'SANDBOX_OWN_ADDRESSES=%s\n' "$own" >>"${env_file:-.env}.own" &&
      mv "${env_file:-.env}.own" "${env_file:-.env}"
  )
}

# The installer writes this exact first line before any other settings.
# Any later mention makes the choice ambiguous; do not parse Compose dotenv.
web_search_state() { # [FILE]
  [ -f "${1:-.env}" ] || return 0
  awk '
    NR == 1 {
      if ($0 !~ /^KUMONREN_WEB_SEARCH=(pending|searxng|kept|off)$/) exit
      state = substr($0, index($0, "=") + 1)
      next
    }
    /KUMONREN_WEB_SEARCH/ { state = ""; exit }
    END { if (state != "") print state }
  ' "${1:-.env}"
}

# One lock on the directory of the installation, held until the shell that took
# it ends. Take it once: a second time in the same process tree waits for ever.
lock_web_search() { # [DIRECTORY]
  command -v flock >/dev/null || {
    echo "Web search: install util-linux for flock before changing this installation." >&2
    return 1
  }
  exec 8<"${1:-.}" && flock -x 8
}

write_web_search_marker() ( # initial|replace CHOICE
  web_tmp=$(mktemp .env.web.XXXXXX) || return 1
  trap 'rm -f -- "$web_tmp"' EXIT
  if [ "$1" = initial ]; then
    printf 'KUMONREN_WEB_SEARCH=%s\n' "$2" >"$web_tmp" || return 1
  else
    sed "1s/^KUMONREN_WEB_SEARCH=.*$/KUMONREN_WEB_SEARCH=$2/" .env >"$web_tmp" || return 1
  fi
  mv -fT -- "$web_tmp" .env || return 1
)

# What the installer decided: only a setup that still waits changes.
record_web_search_choice() {
  web_state=$(web_search_state) || return 1
  [ "$web_state" != pending ] || write_web_search_marker replace "$1"
}

# What web.sh was told to do: an installation without a marker gets none.
manage_web_search_choice() {
  web_state=$(web_search_state) || return 1
  [ -z "$web_state" ] || write_web_search_marker replace "$1"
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

# The caller holds the lock until it has written the settings that go with the choice.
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

disclose_web_search() {
  printf '%s\n' 'Web search: search queries go through the local SearXNG and its proxy to external search engines;' \
    'page reads go through the proxy to the requested public sites.' >&2
}

start_web_search() { # COMPOSE [ARGUMENT...]
  "$@" up --detach --wait --no-build web-search searxng web-egress </dev/null
}

# Sets up a pending installation. Of one that has search it only starts the services.
configure_web_search() ( # SERVER_FILE COMPOSE [ARGUMENT...]
  lock_web_search || {
    echo "Web search setup: could not lock the installation; no changes attempted." >&2
    return 1
  }
  web_state=$(web_search_state) || {
    echo "Web search setup: could not read the installer marker; no changes attempted." >&2
    return 1
  }
  search=$1
  shift
  case "$web_state" in
    pending) ;;
    searxng)
      start_web_search "$@" || {
        echo "Web search: the services did not start; the MCP catalog was not changed. Run the installer again to retry." >&2
        return 1
      }
      echo "Web search: local SearXNG services are running; the MCP catalog was not changed."
      return 0
      ;;
    *) return 0 ;;
  esac
  # The hub checks the catalog and enables a new entry in one transaction.
  disclose_web_search || return 1
  start_web_search "$@" || {
    echo "Web search setup: the services did not start; nothing was published. Run the installer again to retry." >&2
    return 1
  }
  outcome=$("$@" exec -T hub /app/entrypoint.sh run server publish-if-empty local company web /dev/stdin \
    <"$search") || outcome=
  case "$outcome" in
    published)
      if ! record_web_search_choice searxng; then
        echo "Web search setup: published to the hub, but could not record completion; check the hub's MCP servers." >&2
        return 1
      fi
      echo "SearXNG web search configured in the hub; search engine availability was not checked."
      ;;
    occupied)
      if ! record_web_search_choice kept; then
        echo "Web search setup: could not record the existing catalog choice; no hub changes attempted." >&2
        return 1
      fi
      echo "Web search setup: existing MCP configuration left unchanged."
      ;;
    *)
      echo "Web search setup did not complete; it may already be configured. Check the hub's MCP servers." >&2
      return 1
      ;;
  esac
)
