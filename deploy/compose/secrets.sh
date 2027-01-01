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

# For a new .env only: says before anything runs where the queries will go.
# KUMONREN_WEB_SEARCH=off keeps search off, also in an unattended installation.
choose_web_search() {
  if [ "${KUMONREN_WEB_SEARCH:-}" = off ]; then
    add KUMONREN_WEB_SEARCH off
    return
  fi
  add KUMONREN_WEB_SEARCH pending
  echo "Web search will be on, through Exa, a company outside that sees what agents" \
    "ask for. To keep it off, set KUMONREN_WEB_SEARCH=off in .env before the hub" \
    "starts, or run with KUMONREN_WEB_SEARCH=off."
}

# Switches web search through Exa on, which needs no key: once, for a .env that
# says `pending`, so that whoever switches it off later is not overruled. The
# arguments are the text of the server and the command that runs Compose.
add_web_search() {
  grep -q '^KUMONREN_WEB_SEARCH=pending$' .env || return 0
  search=$1
  shift
  "$@" exec -T hub /app/entrypoint.sh run server publish local company web /dev/stdin \
    <"$search" &&
    "$@" exec -T hub /app/entrypoint.sh run server on local company web </dev/null || return 1
  rm -f .env.tmp
  (umask 077 && sed 's/^KUMONREN_WEB_SEARCH=pending$/KUMONREN_WEB_SEARCH=exa/' .env >.env.tmp) &&
    mv .env.tmp .env
  echo "Agents search the web through Exa, a company outside: it sees what they ask for."
}
