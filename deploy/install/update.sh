# shellcheck shell=bash
# shellcheck disable=SC2154 # `kumonren`, which sources this, sets the names
# Updates with a cold copy of all data, and the return to it.
#
# `set -e` does not work in a function that is called in `||`, `if` or `&&`, so
# every step here is chained: a failed one never lets the next one run.

state_value() { # NAME
  sed -n "s/^$1=//p" "$home/update.state"
}

# phase: stopping (data untouched), applying, restoring.
write_state() { # PHASE FROM TO BACKUP
  printf 'phase=%s\nfrom=%s\nto=%s\nbackup=%s\n' "$@" >"$home/update.state.new" &&
    sync "$home/update.state.new" &&
    mv -f "$home/update.state.new" "$home/update.state" &&
    sync "$home"
}

latest_version() {
  local latest
  latest=$(curl -fsSL -m 30 "$(setting KUMONREN_RELEASES)/latest/download/version") || return 1
  latest=${latest#v}
  [[ $latest =~ ^[0-9][A-Za-z0-9._-]*$ ]] || return 1
  echo "$latest"
}

# The release files of VERSION in the staging home, with their sha256 checked.
fetch_release() { # VERSION
  local url tmp=$home/download release=$home/releases/$1 file=kumonren-compose.tar.gz want got
  url=$(setting KUMONREN_RELEASES)/download/v$1
  mkdir -p "$release" "$tmp" &&
    curl -fsSL -o "$tmp/$file" "$url/$file" &&
    curl -fsSL -o "$tmp/$file.sha256" "$url/$file.sha256" &&
    want=$(cut -d ' ' -f 1 <"$tmp/$file.sha256") &&
    got=$(sha256sum <"$tmp/$file" | cut -d ' ' -f 1) || return 1
  [ "$want" = "$got" ] || { say "the download is damaged: its sha256 differs" >&2; return 1; }
  tar -xzf "$tmp/$file" -C "$release" &&
    [ "$(cat "$release/version")" = "$1" ] &&
    chmod -R a+rX "$release" &&
    rm -rf -- "$tmp"
}

stop_sandboxes() {
  local containers
  containers=$(sandboxes) || return 1
  # shellcheck disable=SC2086 # identifiers without spaces
  [ -z "$containers" ] || docker stop $containers >/dev/null
}

stop_all() { # VERSION
  local plan=()
  ! plan_is_on || plan=("${plan_services[@]}")
  compose "$1" stop hub engine launcher mcp-gateway gate "${plan[@]}" &&
    stop_sandboxes &&
    compose "$1" stop garage postgres
}

pack_directory() { # VOLUME_OR_DIRECTORY FILE
  docker run --rm --network none --user 0 -v "$1:/v:ro" --entrypoint tar "$helper" \
    -C /v -cf - . </dev/null >"$2"
}

# Empties it and fills it from the tar, so a second run ends the same.
unpack_directory() { # VOLUME_OR_DIRECTORY FILE
  docker run --rm -i --network none --user 0 -v "$1:/v" --entrypoint sh "$helper" \
    -c 'find /v -mindepth 1 -delete && tar -C /v -xf -' <"$2"
}

# A cold copy: nothing writes while it is made.
copy_data() { # DIRECTORY
  local kind volumes volume
  mkdir -p "$home/backups" &&
    mkdir "$1" "$1/volumes" "$1/sandboxes" &&
    sandboxes --all >"$1/sandbox-containers" || return 1
  for kind in volumes sandboxes; do
    if [ "$kind" = volumes ]; then volumes=$(project_volumes); else volumes=$(sandbox_volumes); fi || return 1
    for volume in $volumes; do
      pack_directory "$volume" "$1/$kind/$volume.tar" || return 1
      if [ "$kind" = sandboxes ]; then
        docker volume inspect --format '{{range $key, $value := .Labels}}{{printf "%s=%s%c" $key $value 0}}{{end}}' \
          "$volume" >"$1/$kind/$volume.labels" || return 1
      fi
    done
  done
  [ -s "$1/volumes/${project}_postgres.tar" ] ||
    { say "the copy of ${project}_postgres is missing" >&2; return 1; }
  copy_plan "$1" &&
    cp "$home/.env" "$1/env" &&
    sync &&
    : >"$1/complete" &&
    sync
}

restore_volume() { # TAR LABEL...
  local file=$1 volume
  volume=$(basename "$file" .tar)
  shift
  docker volume inspect "$volume" >/dev/null 2>&1 ||
    docker volume create "$@" "$volume" >/dev/null || return 1
  unpack_directory "$volume" "$file"
}

remove_new_sandboxes() { # BACKUP
  local containers container
  containers=$(sandboxes --all) || return 1
  for container in $containers; do
    grep -Fxq -- "$container" "$1/sandbox-containers" ||
      docker rm --force --volumes "$container" || return 1
  done
}

remove_new_volumes() { # BACKUP
  local kind volumes volume
  for kind in volumes sandboxes; do
    if [ "$kind" = volumes ]; then volumes=$(project_volumes); else volumes=$(sandbox_volumes); fi || return 1
    for volume in $volumes; do
      [ -f "$1/$kind/$volume.tar" ] || docker volume rm "$volume" || return 1
    done
  done
}

# Use Docker labels, not a target release's Compose files, which may be unusable.
clear_project() { # BACKUP
  local containers networks label="label=com.docker.compose.project=$project"
  containers=$(project_containers --all) || return 1
  # shellcheck disable=SC2086 # identifiers without spaces
  [ -z "$containers" ] || docker rm --force $containers || return 1
  stop_sandboxes &&
    remove_new_sandboxes "$1" || return 1
  networks=$(docker network ls --quiet --filter "$label") || return 1
  # shellcheck disable=SC2086 # identifiers without spaces
  [ -z "$networks" ] || docker network rm $networks || return 1
  remove_sandbox_networks
}

restore_data() { # DIRECTORY
  local file name label labels
  remove_new_volumes "$1" || return 1
  for file in "$1"/volumes/*.tar; do
    [ -e "$file" ] || continue
    name=$(basename "$file" .tar)
    restore_volume "$file" --label "com.docker.compose.project=$project" \
      --label "com.docker.compose.volume=${name#"${project}"_}" || return 1
  done
  for file in "$1"/sandboxes/*.tar; do
    [ -e "$file" ] || continue
    labels=()
    while IFS= read -r -d '' label; do labels+=(--label "$label"); done <"${file%.tar}.labels" ||
      return 1
    restore_volume "$file" "${labels[@]}" || return 1
  done
  # Only a copy of release 0.2.0 has it.
  { [ ! -f "$1/gateway.tar" ] || unpack_directory "$gateway_dir" "$1/gateway.tar"; } &&
    restore_plan "$1" &&
    install -m 600 "$1/env" "$home/.env.new" &&
    mv -f "$home/.env.new" "$home/.env" &&
    sync
}

# Back to the old version. Old code never starts on a newer schema.
give_back() {
  local phase from to backup
  phase=$(state_value phase) && from=$(state_value from) && to=$(state_value to) &&
    backup=$(state_value backup) || return 1
  if [ "$phase" != stopping ]; then
    [ -f "$backup/complete" ] && [ -s "$backup/volumes/${project}_postgres.tar" ] &&
      [ -f "$backup/sandbox-containers" ] ||
      { say "the copy in $backup is not complete" >&2; return 1; }
    write_state restoring "$from" "$to" "$backup" &&
      clear_project "$backup" &&
      restore_data "$backup" || return 1
  fi
  point_current "$from" &&
    start_services "$from" &&
    rm -f "$home/update.state"
}

rollback_message() { # AUTO OR UNDO
  local from backup copied
  from=$(state_value from)
  backup=$(state_value backup)
  if [ "$1" = auto ]; then
    say "The update failed. Returning to $from..."
  elif [ "$(state_value phase)" = applying ]; then
    copied=$(date -u -r "$backup/complete" '+%Y-%m-%d %H:%M:%S UTC') || copied=$backup
    say "Returning to the copy from $copied. Conversations after this copy will be lost."
  fi
  if give_back; then
    say "Kumonren runs version $from again."
  else
    say "The return failed. Run: kumonren update --undo
The copy of the data is in $backup"
    return 1
  fi
}

rollback() { # AUTO OR UNDO
  set +e
  trap '' INT TERM HUP PIPE
  # Keep draining the rollback even if both the terminal and the log fail.
  rollback_message "$1" 2>&1 |
    { tee --output-error=warn -a "$home/rollback.log" || cat >/dev/null; } 2>/dev/null
  return "${PIPESTATUS[0]}"
}

discard_stage() { rm -rf -- "$staging"; }

# Runs when the update ends in any way while there is a state file.
return_on_exit() {
  trap - EXIT
  [ ! -f "$home/update.state" ] || rollback auto
  discard_stage
  exit 1
}

apply() { # FROM TO BACKUP
  write_state applying "$@" &&
    mv -fT -- "$staging/.env" "$home/.env" &&
    point_current "$2" &&
    compose "$2" up --detach --wait --no-build --pull never postgres </dev/null &&
    compose "$2" run --rm --no-deps --pull never -T migrate </dev/null &&
    start_services "$2" --pull never
}

prepare() { # VERSION [--reuse-release]
  local release=$home/releases/$1
  staging=$(mktemp -d "$home/.update.XXXXXX") || fail "cannot make a staging directory"
  trap discard_stage EXIT
  trap 'exit 130' INT TERM HUP
  cp "$home/.env" "$staging/.env" || fail "cannot copy $home/.env"
  if [ "${2-}" = --reuse-release ] && [ -f "$release/release.yaml" ]; then
    if ! mkdir "$staging/releases" || ! ln -s "$release" "$staging/releases/$1"; then
      fail "cannot stage the release files of $1"
    fi
  else
    home="$staging" fetch_release "$1" ||
      fail "the release files of $1 were not downloaded; nothing was changed"
  fi
  # Keep both the release and its settings private until the downloads succeed.
  if ! home="$staging" release_settings "$1" ||
    ! sed -i "s/^KUMONREN_VERSION=.*/KUMONREN_VERSION=$1/" "$staging/.env" >/dev/null; then
    fail "cannot prepare the settings of $1; nothing was changed"
  fi
  docker pull --quiet "$helper" </dev/null || fail "cannot pull $helper; nothing was changed"
  home="$staging" pull_images "$1" --require-pull || fail "not every image could be pulled; nothing was changed"
  if [ ! -L "$staging/releases/$1" ]; then
    if ! rm -rf -- "$release" || ! mv -T "$staging/releases/$1" "$release"; then
      fail "cannot place the release files of $1"
    fi
  fi
}

guard() {
  trap return_on_exit EXIT
  trap 'exit 130' INT TERM HUP
  # A closed pipe of the output must not kill the update half way.
  trap '' PIPE
}

finish() { # VERSION
  rm -f "$home/update.state"
  discard_stage || say "temporary update files were not removed: $staging" >&2
  trap - EXIT INT TERM HUP
  say "Kumonren is updated to $1."
  keep_backups 2 || say "old backups were not removed, see $home/backups"
}

# The newest complete ones; a part of a copy is of no use.
keep_backups() { # NUMBER
  local directory kept=()
  for directory in "$home"/backups/*; do
    [ -d "$directory" ] || continue
    if [ -f "$directory/complete" ]; then
      kept+=("$directory")
    else
      rm -rf -- "${directory:?}" || return 1
    fi
  done
  while [ ${#kept[@]} -gt "$1" ]; do
    rm -rf -- "${kept[0]:?}" || return 1
    kept=("${kept[@]:1}")
  done
}

run_update() { # FROM TO [--reuse-release]
  local backup
  backup=$home/backups/$(date -u +%Y%m%dT%H%M%SZ)-$1
  prepare "$2" "${3-}"
  write_state stopping "$1" "$2" "$backup" || fail "cannot write $home/update.state"
  guard
  say "Stopping Kumonren $1..."
  stop_all "$1" || exit 1
  say "Copying the data to $backup..."
  copy_data "$backup" || exit 1
  say "Starting $2..."
  apply "$1" "$2" "$backup" || exit 1
  finish "$2"
}

continue_update() {
  local phase from to backup
  phase=$(state_value phase)
  from=$(state_value from)
  to=$(state_value to)
  backup=$(state_value backup)
  case "$phase" in
    stopping) run_update "$from" "$to" --reuse-release ;;
    applying)
      [ -f "$backup/complete" ] || fail "the copy in $backup is not complete"
      prepare "$to" --reuse-release
      guard
      apply "$from" "$to" "$backup" || exit 1
      finish "$to"
      ;;
    restoring) fail "a return was under way. Finish it with: kumonren update --undo" ;;
    *) fail "$home/update.state cannot be read" ;;
  esac
}

cmd_update() {
  local mode='' to='' from
  while [ $# -gt 0 ]; do
    case "$1" in
      --check | --continue | --undo)
        [ -z "$mode" ] || fail "only one of --check, --continue and --undo"
        mode=${1#--}
        shift
        ;;
      --version)
        [ $# -ge 2 ] || fail "--version needs a value"
        to=${2#v}
        [[ $to =~ ^[0-9][A-Za-z0-9._-]*$ ]] || fail "not a version: $2"
        shift 2
        ;;
      *) fail "usage: kumonren update [--check | --continue | --undo | --version V]" ;;
    esac
  done
  [ -z "$mode" ] || [ -z "$to" ] || fail "--$mode takes no --version"
  [ -f "$home/.env" ] || fail "Kumonren is not installed in $home"
  if [ "$mode" = check ]; then
    from=$(setting KUMONREN_VERSION)
    to=$(latest_version) || fail "the latest version cannot be read"
    say "installed: $from"
    say "latest:    $to"
    return
  fi
  take_lock
  read_project
  from=$(setting KUMONREN_VERSION)
  case "$mode" in
    continue | undo)
      [ -f "$home/update.state" ] || fail "no update was interrupted"
      if [ "$mode" = continue ]; then
        continue_update
      else
        rollback undo || return 1
      fi
      return
      ;;
  esac
  refuse_interrupted
  [ -n "$to" ] || to=$(latest_version) || fail "the latest version cannot be read"
  [ "$to" != "$from" ] || { say "Kumonren is already at $from."; return; }
  [ "$(printf '%s\n%s\n' "$from" "$to" | sort -V | tail -n 1)" = "$to" ] ||
    fail "$to is older than $from: a downgrade is not possible"
  [ -f "$home/releases/$from/release.yaml" ] || fail "the release files of $from are missing: run kumonren install"
  run_update "$from" "$to"
}
