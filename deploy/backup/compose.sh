# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154 # common.sh sets and reads the shared names
# The adapter for deploy/compose, sourced by common.sh, which says what each
# function does. Another installation than that of up.sh is named as for Docker
# Compose itself: COMPOSE_PROJECT_NAME, COMPOSE_ENV_FILES, here one file, and
# COMPOSE_FILE.
compose_dir="$here/../compose"
# A release bundle holds its files without the directory.
[ -d "$compose_dir" ] || compose_dir="$here/.."
compose_dir="$(cd "$compose_dir" && pwd)"
env_file="$compose_dir/.env"
if [ -n "${COMPOSE_ENV_FILES:-}" ]; then
  # `compose` changes the directory, and a restore may have to make the file.
  env_file="$(realpath -m -- "$COMPOSE_ENV_FILES")"
  export COMPOSE_ENV_FILES="$env_file"
fi
# Where OpenShell keeps its database, its keys and what sandboxes sign in with.
gateway_dir=/var/lib/kumonren-openshell
shared=''
# The settings that a backup copies. Only these: a new setting may be a secret.
settings="KUMONREN_MODEL_URL KUMONREN_MODEL_FORMAT KUMONREN_MODEL_TIMEOUT_SECONDS KUMONREN_CLAIM_SECONDS KUMONREN_TURNS_PER_PERSON
  KUMONREN_KEEP_CONVERSATIONS_DAYS KUMONREN_KEEP_MEMORY_DAYS
  KUMONREN_AUTONOMY KUMONREN_DATABASE_CONNECTIONS KUMONREN_STALL_WARN_SECONDS KUMONREN_STALL_GRACE_SECONDS
  KUMONREN_STALL_RECOVERIES KUMONREN_UPDATE_URL KUMONREN_LANGFUSE_URL KUMONREN_TRACES_TEXTS KUMONREN_AIRFLOW
  KUMONREN_MATTERMOST_CALLS_WORKER KUMONREN_MEDIA_SETUP_URLS KUMONREN_TEAMS_APP_ID KUMONREN_TEAMS_TENANT_ID
  KUMONREN_WHATSAPP_PHONE_ID KUMONREN_WHATSAPP_TEMPLATE SANDBOX_IMAGES SANDBOX_SIZES
  KUMONREN_MODEL KUMONREN_REPORT_A KUMONREN_REPORT_B KUMONREN_MODEL_PROFILE KUMONREN_MODEL_IMAGE_TOKENS KUMONREN_REASONING_EFFORT KUMONREN_PROMPT_CACHE KUMONREN_CACHED_INPUT_PRICE KUMONREN_CACHE_WRITE_PRICE KUMONREN_PRICE_VERSION
  KUMONREN_INPUT_PRICE KUMONREN_OUTPUT_PRICE KUMONREN_MAX_OUTPUT_TOKENS KUMONREN_CONTEXT_TOKENS
  KUMONREN_BUDGET_MICRO KUMONREN_DAY_BUDGET_MICRO KUMONREN_TURN_LIMIT_MICRO KUMONREN_TURN_REQUEST_LIMIT
  KUMONREN_APPROVAL_SECONDS KUMONREN_REFUSE_NEW_ADDRESSES KUMONREN_ENGINE_CONCURRENCY KUMONREN_ENGINE_STEER_POLICY
  KUMONREN_VERSION KUMONREN_REGISTRY KUMONREN_IMAGE_MIRROR KUMONREN_PORT KUMONREN_TEAM_SETUP
  KUMONREN_OIDC_ISSUER KUMONREN_OIDC_CLIENT_ID KUMONREN_OIDC_SCOPES KUMONREN_PUBLIC_URL KUMONREN_OIDC_CALLBACK_PATH
  KUMONREN_ADMISSION KUMONREN_FIRST_ADMINISTRATOR
  KUMONREN_OIDC_PARAMS KUMONREN_OIDC_REQUIRED_CLAIM KUMONREN_SCIM_GROUPS KUMONREN_SCIM_ALLOWED_GROUPS KUMONREN_SCIM_CLAIM
  KUMONREN_MATTERMOST_URL KUMONREN_WEBHOOK_HOSTS KUMONREN_SKILL_GIT_HOSTS SANDBOX_HOSTS SANDBOX_IDLE_SECONDS COMPOSE_FILE
  KUMONREN_MEMORY_ENGINE KUMONREN_HINDSIGHT_URL KUMONREN_HINDSIGHT_LOCAL_HTTP
  KUMONREN_EMBEDDINGS_URL KUMONREN_RERANKER_URL
  KUMONREN_TRANSCRIPTION_URL KUMONREN_TRANSCRIPTION_MODEL KUMONREN_TRANSCRIPTION_PRICE
  KUMONREN_SPEECH_URL KUMONREN_SPEECH_MODEL KUMONREN_SPEECH_VOICE KUMONREN_SPEECH_PRICE
  KUMONREN_IMAGE_GENERATION_URL KUMONREN_IMAGE_GENERATION_MODEL KUMONREN_IMAGE_GENERATION_PRICE
  KUMONREN_VIDEO_GENERATION_URL KUMONREN_VIDEO_GENERATION_MODEL KUMONREN_VIDEO_GENERATION_PRICE
  KUMONREN_VIDEO_ANALYSIS_URL KUMONREN_VIDEO_ANALYSIS_MODEL KUMONREN_VIDEO_ANALYSIS_PRICE"
# shellcheck source=../compose/secrets.sh
. "$compose_dir/secrets.sh"
# The key that is only accepted while keys change is as old as the others.
old_secrets="${own_secrets:?} KUMONREN_TURN_KEY_OTHER"
# Opens the keys of MCP servers in the restored database, so a new one is wrong.
# Compose never starts without it, and a backup from before it does not name it.
kept_secret=KUMONREN_MCP_SECRET

compose() { (cd "$compose_dir" && docker compose "$@"); }

is_one_of() { # NAME LIST
  local one
  for one in $2; do
    [ "$1" != "$one" ] || return 0
  done
  return 1
}

in_environment() { printenv "$1" >/dev/null; }
in_env_file() { grep -qs "^$1=" "$env_file"; }

is_s3_migration_setting() {
  [[ $1 == KUMONREN_S3_OLD_* || $1 == KUMONREN_S3_DEFAULT_OLD_* ]]
}

close_platform() { [ -z "$shared" ] || rm -rf -- "${shared:?}"; }

open_launcher() {
  LAUNCHER_URL=http://127.0.0.1:4100
  # The setup of a team writes each value in quotes.
  LAUNCHER_TOKEN="$(sed -n 's/^LAUNCHER_TOKEN=//p' "$env_file" | tr -d '"')"
  [ -n "$LAUNCHER_TOKEN" ] || fail "no LAUNCHER_TOKEN in $env_file"
}

# Only the containers know the name of the service, and it has no port outside.
reach_bucket() {
  local container address
  [ "$S3_URL" = http://garage:3900 ] || return 0
  container="$(compose ps --quiet garage)"
  address="$(docker inspect --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' \
    "${container:?garage does not run}")"
  S3_URL="http://$address:3900"
}

in_sandbox() {
  local called="$1" container
  shift
  # OpenShell takes 19 characters: `called` of packages/sandbox does the same.
  [ "${#called}" -le 19 ] || called="h-$(printf %s "$called" | sha256sum | cut -c 1-17)"
  container="$(docker ps --quiet --filter "label=openshell.ai/sandbox-name=$called" \
    --filter label=openshell.ai/isolation-role=sandbox)"
  [[ $container =~ ^[0-9a-f]+$ ]] || fail "not one container of the sandbox: '$container'"
  docker exec --interactive --user 10001:10001 "$container" "$@"
}

check_dump() { compose exec -T postgres pg_restore --file /dev/null; }

# Backup

open_database() { :; }
# The index of the memory engine `postgres` is built again from the records.
dump_database() {
  compose exec -T postgres pg_dump -U kumonren -Fc --exclude-table-data=memory.vector kumonren </dev/null
}
hub_command() { compose exec -T hub /app/entrypoint.sh run "$@" </dev/null; }
hub_shell() { compose exec -T hub sh -c "$1" </dev/null; }

# The installer's choice of web search for one computer, as its first line. A
# team has none, and an unclear one is not kept.
web_search_line() { # FILE
  local state
  ! grep -qs '^KUMONREN_TEAM_SETUP=' "$1" || return 0
  state=$(web_search_state "$1") || fail "cannot read $1"
  [ -z "$state" ] || printf 'KUMONREN_WEB_SEARCH=%s\n' "$state"
}

copy_settings() {
  local line name
  {
  web_search_line "$env_file"
  while IFS= read -r line || [ -n "$line" ]; do
    [[ $line =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] || continue
    name="${BASH_REMATCH[1]}"
    is_s3_migration_setting "$name" && continue
    [ "$name" != KUMONREN_WEB_SEARCH ] || continue
    # An address may hold a password: https://user:password@host.
    if [[ ${BASH_REMATCH[2]} != *@* ]] && is_one_of "$name" "$settings"; then
      printf '%s\n' "$line"
    else
      printf '# left out: %s\n' "$name"
    fi
  done <"$env_file"
  } >"$1/config.env"
}

# Puts the choice of the backup before the other lines. One that the operator
# wrote into the new file stays as it is.
restore_web_search() { # BACKUP
  local line target new
  line=$(web_search_line "$1/config.env")
  [ -n "$line" ] || return 0
  ! grep -q KUMONREN_WEB_SEARCH "$env_file" || return 0
  target=$(realpath -m -- "$env_file")
  new=$(mktemp "$target.web.XXXXXX") || fail "cannot write beside $env_file"
  { printf '%s\n' "$line" && cat -- "$target"; } >"$new" || fail "cannot write $env_file"
  mv -fT -- "$new" "$target" || fail "cannot write $env_file"
}

# Restore

check_clean() {
  local name missing='' volume
  [ -f "$1/config.env" ] || fail "$1 is no backup of Compose"
  for name in $old_secrets; do
    # Compose prefers the environment to the file.
    ! in_environment "$name" || fail "$name is set in the environment, but a restore makes new secrets"
    ! in_env_file "$name" ||
      fail "$env_file has $name of an earlier installation: move the file away, or take its old secrets out"
  done
  # shellcheck disable=SC2013 # names without spaces
  for name in "$kept_secret" $(sed -n "s/^# left out: //p" "$1/config.env" | grep -vx "$kept_secret"); do
    is_s3_migration_setting "$name" && continue
    if ! is_one_of "$name" "$old_secrets" && ! in_environment "$name" && ! in_env_file "$name"; then
      missing+=" $name"
    fi
  done
  [ -z "$missing" ] ||
    fail "a backup holds no secrets. Write these into a new $env_file first:$missing"
  volume="$(docker volume ls --quiet --filter "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME:-kumonren}" \
    --filter label=com.docker.compose.volume=postgres)"
  [ -z "$volume" ] || fail "there is a database already, in the volume $volume"
  [ -z "$(docker ps --all --quiet --filter label=openshell.ai/sandbox-name)" ] ||
    fail "sandbox containers already exist. Removing them may permanently delete their files, including files retained by a personal uninstall. Use a clean Docker host or back up the files before removal."
  # Its keys would let an old sandbox in.
  [ ! -e "$gateway_dir" ] || fail "$gateway_dir is left of an earlier installation"
}

# Otherwise it runs the published images of a version.
builds_images() {
  local files
  # Docker Compose 2.38 reads no volume like ${NAME:-/dev/null} without interpolation.
  files="$(compose config)" || fail "Docker Compose does not read its files"
  [[ $files == *$'\n    build:\n'* ]]
}

start_database() {
  local line services
  (
    # The same lock as up.sh and web.sh take for the .env there.
    lock_web_search "$compose_dir" || exit 1
    touch "$env_file"
    # The operator may have left the last line open.
    [ -z "$(tail -c 1 "$env_file")" ] || echo >>"$env_file"
    add_secrets
    restore_web_search "$1"
    while IFS= read -r line; do
      [[ $line != '#'* && $line != KUMONREN_WEB_SEARCH=* ]] || continue
      add "${line%%=*}" "${line#*=}"
    done <"$1/config.env"
  )
  if builds_images; then
    (cd "$compose_dir" && docker build -f ../sandbox.Dockerfile -t kumonren-sandbox ../..)
    compose build migrate hub engine launcher
  fi
  compose up --detach --wait postgres
  # The hub of a team reads its certificates from there, in `hub_alone` too.
  services="$(compose config --services)"
  if grep -qx team-config <<<"$services"; then
    compose run --rm --no-deps -T team-config </dev/null
  fi
}

database_answer() { compose exec -T postgres psql -U kumonren -d kumonren -XAtc "$1" </dev/null; }

load_database() {
  compose exec -T postgres pg_restore -U kumonren -d kumonren --no-owner --no-acl \
    --exit-on-error --single-transaction
}

migrate() { compose run --rm --no-deps -T migrate </dev/null; }

# A container for one command of the hub: no server starts.
hub_alone() { compose run --rm --no-deps -T "$@" </dev/null; }

mark_restored() {
  if [ $# -eq 0 ]; then
    hub_alone hub restored --without-rights
  else
    # The user of the image has to read the file, but nobody else on this
    # computer: only its owner may enter the directory.
    shared="$(mktemp -d)"
    install -m 0444 "$1" "$shared/rights.tsv"
    hub_alone --volume "$shared/rights.tsv:/rights.tsv:ro" hub restored /rights.tsv
  fi
}

restored_shell() {
  compose up --detach --wait garage
  hub_alone --entrypoint sh hub -c "$1"
}

restored_command() { hub_alone hub "$@"; }

start_launcher() {
  compose up --detach --wait launcher
  open_launcher
}

start_rest() {
  local services=(hub engine launcher mcp-gateway)
  # The stand-in for a model is part of the demonstration of up.sh.
  ! builds_images || services=(hub engine provider launcher mcp-gateway)
  compose up --detach --wait "${services[@]}"
}
