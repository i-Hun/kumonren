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

# The search services that need no key. Exa is the server `web`; each of these
# stands beside it as `web-NAME`, for when another one refuses.
other_searches="parallel keenable firecrawl"

# The arguments are the text of a server, its name and the command that runs
# Compose.
switch_search_on() {
  search_text=$1
  search_name=$2
  shift 2
  "$@" exec -T hub /app/entrypoint.sh run server publish local company "$search_name" /dev/stdin \
    <"$search_text" &&
    "$@" exec -T hub /app/entrypoint.sh run server on local company "$search_name" </dev/null
}

# The arguments are the folder of the texts and the command that runs Compose.
switch_keyless_searches_on() {
  searches=$1
  shift
  switch_search_on "$searches/exa.json" web "$@" || return 1
  for search in $other_searches; do
    switch_search_on "$searches/$search.json" "web-$search" "$@" || return 1
  done
}

# For a new installation, which says `pending` in its .env: once, so that whoever
# switches one off later is not overruled. The arguments are as above.
add_web_search() {
  grep -q '^KUMONREN_WEB_SEARCH=pending$' .env || return 0
  switch_keyless_searches_on "$@" || return 1
  rm -f .env.tmp
  (umask 077 && sed 's/^KUMONREN_WEB_SEARCH=pending$/KUMONREN_WEB_SEARCH=exa/' .env >.env.tmp) &&
    mv .env.tmp .env
  echo "Agents search the web through Exa, Parallel, Keenable and Firecrawl," \
    "companies outside: each sees what agents ask it for."
}
