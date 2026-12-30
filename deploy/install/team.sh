# shellcheck shell=bash
# shellcheck disable=SC2154 # `kumonren`, which sources this, sets home and here.

# The same path inside and outside the container. Quote Docker's CSV fields so
# directories and files with commas are still one argument.
team_mount() { # PATH [readonly]
  local path quoted
  path=$(realpath -ms -- "$1")
  [ "$path" != / ] || fail "choose a path below / for team setup"
  [ -z "${mounted[$path]+seen}" ] || return 0
  mounted[$path]=1
  quoted=${path//\"/\"\"}
  run+=(--mount "type=bind,\"source=$quoted\",\"target=$quoted\"${2:+,$2}")
}

team_client() { # wizard|check SETUP-ARGUMENTS...
  local mode=$1 version registry name arg file output='' next=''
  local -a run=(docker run --rm --pull never -i)
  local -A mounted=()
  shift
  for arg do
    if [ -n "$next" ]; then
      output=$arg
      next=''
    elif [ "$arg" = --output ]; then
      next=output
    fi
  done

  version=${KUMONREN_VERSION:-$(setting KUMONREN_VERSION)}
  if [ -z "$version" ] && [ -f "$here/version" ]; then
    read -r version < "$here/version"
  fi
  registry=${KUMONREN_REGISTRY:-}
  if [ -z "$registry" ]; then
    if [ -n "${KUMONREN_IMAGE_MIRROR:-}" ]; then
      registry=${KUMONREN_IMAGE_MIRROR}/ghcr.io/i-hun
    else
      registry=$(setting KUMONREN_REGISTRY)
    fi
  fi
  registry=${registry:-ghcr.io/i-hun}
  [ -n "$version" ] || fail 'no release version: use a release bundle or set KUMONREN_VERSION'

  if [ -t 0 ] && [ -t 1 ]; then run+=(-t); fi
  run+=(--user "$(id -u):$(id -g)" --workdir "$PWD")
  if [ "$mode" = check ] && [ -n "$output" ]; then
    run+=(--network none)
    [ ! -d "$output" ] || team_mount "$output" readonly
  else
    run+=(--network host --add-host host.docker.internal:host-gateway)
    if [ "$mode" = check ]; then
      file=$home/client/client.json
      [ ! -f "$file" ] || team_mount "$file" readonly
      run+=(-e "KUMONREN_CONFIG=$file" -e KUMONREN_URL -e KUMONREN_TOKEN)
    else
      if [ -n "$output" ]; then
        output=$(realpath -ms -- "$output")
        while [ ! -d "$output" ]; do output=$(dirname -- "$output"); done
        team_mount "$output"
      fi
      run+=(-e "KUMONREN_COMPOSE_DIR=$here" -e "KUMONREN_VERSION=$version")
      for name in KUMONREN_{PUBLIC_URL,ADMISSION,FIRST_ADMINISTRATOR,FIRST_ADMINISTRATOR_EMAIL} \
        KUMONREN_OIDC_{ISSUER,CLIENT_ID,CLIENT_SECRET,CALLBACK_PATH,SCOPES} \
        KUMONREN_{MODEL,MODEL_URL,MODEL_KEY,MODEL_PROFILE,MODEL_TIMEOUT_SECONDS} \
        KUMONREN_{INPUT_PRICE,OUTPUT_PRICE,CONTEXT_TOKENS,MAX_OUTPUT_TOKENS,BUDGET_MICRO,TURN_LIMIT_MICRO,TURN_REQUEST_LIMIT} \
        KUMONREN_{PORT,IMAGE_MIRROR,REGISTRY,TEAM_CHAT,SETUP_PUBLIC_PROBE,SETUP_SECRET_NAME,SETUP_ADMIN_BY} \
        KUMONREN_{MATTERMOST_URL,MATTERMOST_TOKEN,SLACK_APP_TOKEN,SLACK_BOT_TOKEN,TELEGRAM_TOKEN} \
        DATABASE_{URL,DIRECT_URL} KUMONREN_S3_{URL,REGION,BUCKET,ACCESS_KEY,SECRET_KEY}; do
        run+=(-e "$name")
      done
      for name in KUMONREN_CA_FILE KUMONREN_{OIDC_CLIENT_SECRET,MODEL_KEY,MATTERMOST_TOKEN,SLACK_APP_TOKEN,SLACK_BOT_TOKEN,TELEGRAM_TOKEN}_FILE \
        DATABASE_{URL,DIRECT_URL}_FILE KUMONREN_S3_{ACCESS_KEY,SECRET_KEY}_FILE; do
        run+=(-e "$name")
        file=${!name-}
        [ -z "$file" ] || [ ! -f "$file" ] || team_mount "$file" readonly
      done
    fi
  fi
  exec "${run[@]}" "$registry/kumonren-cli:$version" setup "$@"
}

setup_command() {
  local arg
  if [ "${1-}" = check ]; then team_client check "$@"; fi
  for arg do
    if [ "$arg" = --team ]; then team_client wizard "$@"; fi
  done
  cmd_setup "$@"
}
