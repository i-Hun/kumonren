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
code_hosts="$code_hosts,repo.hex.pm,builds.hex.pm,rubygems.org,repo.maven.apache.org,repo1.maven.org,deb.debian.org"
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
