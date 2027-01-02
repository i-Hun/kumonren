# shellcheck shell=bash
# shellcheck disable=SC2154 # `kumonren`, which sources this, sets the names
# install, status and uninstall.

# Where OpenShell of release 0.2.0 kept its state.
gateway_dir=/var/lib/kumonren-openshell
helper=postgres:18-alpine@sha256:8b91ad9fee480dd9c050dd82285299bd6922db2a7cf19afb00fdb936ec561ce5

port_listens() { # PORT
  local hex
  hex=$(printf '%04X' "$1")
  # A computer without IPv6 has no tcp6, and that must not hide a match.
  awk -v port=":$hex" '$4 == "0A" && substr($2, length($2) - 4) == port {found = 1} END {exit !found}' \
    <(cat /proc/net/tcp /proc/net/tcp6 2>/dev/null)
}

# Collects every problem, so one run tells all of them. Changes nothing.
check_computer() { # RECORDED VERSION (empty on first install)
  local problems=() engine compose_version port one containers volumes
  [ "$(uname -s)" = Linux ] || problems+=("this is not Linux: install on a Linux computer")
  [ "$(uname -m)" = x86_64 ] || problems+=("the processor is not x86_64: use an x86_64 computer")
  command -v flock >/dev/null || problems+=("flock is missing: install util-linux")
  command -v curl >/dev/null || problems+=("curl is missing: install curl")
  if ! command -v docker >/dev/null; then
    problems+=("docker is missing: install Docker Engine, docs.docker.com/engine/install")
  elif ! engine=$(docker version --format '{{.Server.Version}}' 2>/dev/null); then
    problems+=("Docker does not answer this user: start it, and add the user to the group docker (sudo usermod -aG docker \$USER, then sign in again)")
  else
    [[ ${engine%%.*} =~ ^[0-9]+$ ]] && [ "${engine%%.*}" -ge 28 ] ||
      problems+=("Docker Engine $engine is older than 28: update it")
    compose_version=$(docker_compose version --short 2>/dev/null) || compose_version=''
    compose_version=${compose_version#v}
    [[ ${compose_version%%.*} =~ ^[0-9]+$ ]] && [ "${compose_version%%.*}" -ge 2 ] ||
      problems+=("docker compose v2 is missing: install the package docker-compose-plugin")
    if [ -z "$(project_containers 2>/dev/null)" ]; then
      port=$(setting KUMONREN_PORT)
      port=${port:-${KUMONREN_PORT:-4000}}
      for one in "$port" 4100; do
        ! port_listens "$one" ||
          problems+=("port $one is taken: stop the program that listens on it$([ "$one" != "$port" ] || echo ', or set KUMONREN_PORT')")
      done
    fi
    if [ -z "$1" ]; then
      if ! containers=$(project_containers --all) || ! volumes=$(project_volumes); then
        problems+=("Docker could not check whether Compose project $project is already in use")
      elif [ -n "$containers$volumes" ]; then
        problems+=("Compose project $project already has containers or volumes: choose an unused project name")
      elif docker volume inspect "${project}_postgres" >/dev/null 2>&1; then
        problems+=("the volume ${project}_postgres already exists: use the installation that owns it, or choose an unused project name")
      fi
    fi
  fi
  if [ -e "$link" ] && [ ! -L "$link" ]; then
    problems+=("$link is another program: move it away")
  fi
  [ ${#problems[@]} -eq 0 ] || {
    printf 'Kumonren cannot be installed, nothing was changed:\n' >&2
    printf '  - %s\n' "${problems[@]}" >&2
    exit 1
  }
}

# Copies the release files that this script is part of.
place_release() { # VERSION
  local target=$home/releases/$1
  mkdir -p "$home/releases"
  if [ ! "$here" -ef "$target" ]; then
    rm -rf -- "$target.new"
    cp -R "$here" "$target.new"
    rm -rf -- "${target:?}"
    mv -T "$target.new" "$target"
  fi
  # Users of containers read the files that are mounted into them.
  chmod -R a+rX "$target"
}

# Keeps every value that is there already.
write_settings() { # VERSION [INSTALL_RELEASE_DIRECTORY]
  local releases=${KUMONREN_RELEASES:-https://github.com/i-Hun/kumonren/releases}
  (
    cd "$home" || exit 1
    # Only a new installation gets the open hosts: an update opens nothing.
    new=
    if [ "$#" -eq 2 ]; then
      # The installer handles opt-out even when restarting an older release.
      # shellcheck source=../compose/secrets.sh
      . "$here/secrets.sh" || exit 1
      # Held until this subshell ends, over the choice and the other settings.
      lock_web_search || exit 1
      if env_needs_install_defaults; then new=1; fi
      prepare_web_search || fail "could not record the installer web search choice in $home/.env"
      # shellcheck source=../compose/secrets.sh
      [ "$2" = "$here" ] || . "$2/secrets.sh" || exit 1
    else
      # Update uses the target release's settings, not its installer choices.
      [ -s .env ] || new=1
      # shellcheck source=../compose/secrets.sh
      . "$home/releases/$1/secrets.sh" || exit 1
    fi
    { [ ! -s .env ] || [ -z "$(tail -c 1 .env)" ] || echo >>.env; } &&
      add_secrets &&
      add COMPOSE_PROJECT_NAME "$project" &&
      add KUMONREN_MCP_SECRET "$(secret)" &&
      add KUMONREN_VERSION "$1" &&
      add KUMONREN_REGISTRY "${KUMONREN_REGISTRY:-ghcr.io/i-hun}" &&
      add KUMONREN_PORT "${KUMONREN_PORT:-4000}" &&
      add KUMONREN_RELEASES "$releases" &&
      add KUMONREN_UPDATE_URL "${KUMONREN_UPDATE_URL-$releases/latest/download/version}" &&
      # Stand-ins until a model is connected in the web UI.
      add KUMONREN_MODEL_URL http://model.invalid/v1 &&
      add KUMONREN_MODEL_KEY "$(secret)" &&
      add KUMONREN_MODEL connect-a-model &&
      add KUMONREN_MODEL_PROFILE guided &&
      add KUMONREN_MODEL_TIMEOUT_SECONDS 180 &&
      add KUMONREN_PRICE_VERSION unset-1 &&
      add KUMONREN_INPUT_PRICE 1000000 &&
      add KUMONREN_OUTPUT_PRICE 1000000 &&
      add KUMONREN_MAX_OUTPUT_TOKENS 8000 &&
      add KUMONREN_CONTEXT_TOKENS 128000 &&
      # The day limit first: an interrupted run must not leave an endless budget.
      { [ -z "$new" ] || add KUMONREN_DAY_BUDGET_MICRO 1000000000; } &&
      { [ -z "$new" ] || add KUMONREN_BUDGET_MICRO 1000000000000; } &&
      add KUMONREN_BUDGET_MICRO 20000000 &&
      add KUMONREN_TURN_LIMIT_MICRO 2000000 &&
      add KUMONREN_TURN_REQUEST_LIMIT 1000 &&
      { [ -z "$new" ] || add SANDBOX_HOSTS "*"; } &&
      # The script of release 0.2.0 starts this one, and it does not know of them.
      { [ "$#" -eq 2 ] || note_own_addresses; }
  )
}

# Use the settings shipped with that release, without replacing our functions.
release_settings() (
  # shellcheck source=/dev/null
  . "$home/releases/$1/manage.sh" &&
    write_settings "$1"
)

cmd_install() {
  local version recorded name release=$here
  [ $# -eq 0 ] || fail "install takes no arguments; a version is chosen with install.sh --version X"
  version=$(cat "$here/version" 2>/dev/null) || fail "no release files beside $here/kumonren"
  mkdir -p "$home"
  take_lock
  refuse_interrupted
  recorded=$(setting KUMONREN_VERSION)
  project=$(setting COMPOSE_PROJECT_NAME)
  if [ -z "$recorded" ]; then
    project=${project:-${COMPOSE_PROJECT_NAME:-kumonren}}
    for name in releases backups client chatgpt; do
      [ ! -e "$home/$name" ] && [ ! -L "$home/$name" ] ||
        fail "$home/$name already exists: choose another KUMONREN_HOME"
    done
  fi
  check_project
  check_computer "$recorded"
  if [ -n "$recorded" ] && [ "$recorded" != "$version" ]; then
    # New code never starts on old data without a backup: that is `update`.
    [ -f "$home/releases/$recorded/release.yaml" ] ||
      fail "this installation is of version $recorded: run install.sh with --version $recorded"
    say "This installation is of version $recorded and stays so. A newer one: kumonren update"
    version=$recorded
    release=$home/releases/$recorded
  fi
  # Record the choice before .env has other settings and before releases exists.
  write_settings "$version" "$release"
  if [ "$release" = "$here" ]; then
    place_release "$version"
  fi
  point_current "$version"
  mkdir -p "$(dirname "$link")"
  ln -sfn "$home/current/kumonren" "$link"
  pull_images "$version" || fail "not every image is here; run the same command again"
  start_services "$version" ||
    fail "Kumonren did not start. See: kumonren status, and: docker compose -p $project logs"
  if [ "$release" = "$here" ]; then
    (
      cd "$home" || exit 1
      # shellcheck source=../compose/secrets.sh
      . "$here/secrets.sh" || exit 1
      configure_web_search "$here/web/server.json" compose "$version"
    ) || :
  fi
  installed_message
  # The wizard is a command of its own and takes the lock itself.
  exec 9>&-
  offer_setup "$version"
}

installed_message() {
  say
  say "Kumonren runs: http://localhost:$(setting KUMONREN_PORT)/app/"
  say "Sign in with this token: $(setting KUMONREN_TOKEN)"
  say "It is kept as KUMONREN_TOKEN in $home/.env"
  say "Then connect your model: kumonren setup, or the Models page."
  say "To manage it: kumonren status, kumonren update, kumonren help"
  [[ :$PATH: == *:"$HOME/.local/bin":* ]] ||
    say "$HOME/.local/bin is not in PATH: add it, or call $link"
  [ "$home" = "$HOME/.kumonren" ] || say "Keep KUMONREN_HOME=$home set for these commands."
}

cmd_status() {
  local version port
  [ $# -eq 0 ] || fail "status takes no arguments"
  version=$(setting KUMONREN_VERSION)
  [ -n "$version" ] || fail "Kumonren is not installed in $home"
  read_project
  port=$(setting KUMONREN_PORT)
  say "version:  $version"
  say "address:  http://localhost:$port/app/"
  say "settings: $home/.env"
  [ ! -f "$home/update.state" ] ||
    say "An update was interrupted: kumonren update --continue, or kumonren update --undo"
  compose "$version" ps || say "docker compose did not list the containers"
  if answers "$port"; then
    say "the hub answers"
  else
    say "the hub does not answer"
    return 1
  fi
}

cmd_uninstall() {
  local delete='' version containers=''
  case "$*" in
    '') ;;
    --delete-data) delete=1 ;;
    *) fail "usage: kumonren uninstall [--delete-data]" ;;
  esac
  [ -f "$home/.env" ] || fail "Kumonren is not installed in $home"
  take_lock
  refuse_interrupted
  version=$(setting KUMONREN_VERSION)
  [ -n "$version" ] || fail "Kumonren is not installed in $home"
  read_project
  if [ -f "$home/releases/$version/release.yaml" ]; then
    compose "$version" --profile web down --remove-orphans || fail "the containers were not removed"
  fi
  if [ -z "$delete" ]; then
    stop_sandboxes || fail "the sandboxes were not stopped"
  else
    containers=$(sandboxes --all) || fail "Docker does not list the sandboxes"
    # shellcheck disable=SC2086 # identifiers without spaces
    [ -z "$containers" ] || docker rm --force --volumes $containers >/dev/null || fail "the sandboxes were not removed"
    delete_data
  fi
  remove_sandbox_networks || fail "the networks of the sandboxes were not removed"
  [ "$(readlink "$link" 2>/dev/null)" != "$home/current/kumonren" ] || rm -f -- "$link"
  if [ -n "$delete" ]; then
    rm -rf -- "${home:?}/"{releases,current,current.new,backups,client,chatgpt,model-list.yaml,provider-keys.env} ||
      fail "not all installation directories were removed"
    rm -f -- "$home/"{.env,.env.new,update.state.new,rollback.log,lock} ||
      fail "not all installation files were removed"
    rmdir -- "$home" 2>/dev/null || :
    say "Kumonren and its data are removed."
  else
    rm -rf -- "${home:?}/current" "${home:?}/releases"
    say "Kumonren is removed. Its settings, data and backups are kept in $home and in Docker volumes."
    say "Its sandboxes are stopped and kept too. Keep containers named openshell-*: only they say whose files a volume of release 0.2.0 holds."
    say "To bring it back: curl -fsSL $(setting KUMONREN_RELEASES)/download/v$version/install.sh | sh -s -- --version $version"
  fi
}

# A start makes a new one.
remove_sandbox_networks() {
  local networks
  networks=$(sandbox_networks) || return 1
  # shellcheck disable=SC2086 # identifiers without spaces
  [ -z "$networks" ] || docker network rm $networks >/dev/null
}

delete_data() {
  local volumes more
  volumes=$(project_volumes) || fail "Docker does not list the volumes"
  more=$(sandbox_volumes) || fail "Docker does not list the volumes"
  # shellcheck disable=SC2086 # names without spaces
  [ -z "$volumes$more" ] || docker volume rm $volumes $more >/dev/null || fail "the volumes were not removed"
  [ -d "$gateway_dir" ] || return 0
  # Root owns these files, so a container removes them.
  docker run --rm --network none --user 0 -v "$gateway_dir:/v" --entrypoint find "$helper" \
    /v -mindepth 1 -delete || fail "$gateway_dir was not emptied"
}
