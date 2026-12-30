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

team_ca() { # wizard|verify|check
  local path=${KUMONREN_CA_FILE-}
  if [ -z "${KUMONREN_CA_FILE+x}" ]; then
    [ "$1" = wizard ] && [ "$interactive" = yes ] || return 0
    printf 'Private CA PEM path (optional, Enter to skip): '
    IFS= read -r path || fail 'could not read the private CA PEM path'
  fi
  if [ -n "$path" ]; then
    path=$(realpath -e -- "$path") && [ -f "$path" ] && [ -r "$path" ] ||
      fail 'KUMONREN_CA_FILE must name a readable PEM file'
    team_mount "$path" readonly
  fi
  # An explicit empty value also tells the wizard not to prompt again.
  run+=(-e "KUMONREN_CA_FILE=$path")
}

team_config() { # verify|check
  local directory file
  directory=$(realpath -m -- "$home")/team-client
  file=$directory/client.json
  if [ "$1" = verify ] && [ ! -e "$directory" ] && [ ! -L "$directory" ]; then
    mkdir -p -- "$directory"
  fi
  if [ -e "$directory" ] || [ -L "$directory" ]; then
    [ ! -L "$directory" ] && [ -d "$directory" ] && [ -O "$directory" ] &&
      [ "$(stat -c %a -- "$directory")" = 700 ] ||
      fail "team client directory must be owned by you, not a symlink, and mode 700: $directory"
    if [ -e "$file" ] || [ -L "$file" ]; then
      [ ! -L "$file" ] && [ -f "$file" ] && [ -O "$file" ] &&
        [ "$(stat -c %h -- "$file")" = 1 ] ||
        fail "team client configuration must be your own regular file without links: $file"
    fi
  fi
  if [ "$1" = verify ]; then
    team_mount "$directory"
  elif [ -f "$file" ]; then
    team_mount "$file" readonly
  fi
  run+=(-e "KUMONREN_CONFIG=$file")
}

team_client() { # MODE HAS-OUTPUT OUTPUT NON-INTERACTIVE SETUP-ARGUMENTS...
  local mode=$1 has_output=$2 output=$3 non_interactive=$4
  local version registry name file interactive=no
  local -a run=(docker run --rm --pull never -i)
  local -A mounted=()
  shift 4
  if [ -t 0 ] && [ -t 1 ]; then
    run+=(-t)
    [ "$non_interactive" = yes ] || interactive=yes
  fi

  version=${KUMONREN_VERSION:-}
  if [ -z "$version" ] && [ -f "$here/version" ]; then
    read -r version < "$here/version"
  fi
  registry=${KUMONREN_REGISTRY:-}
  if [ -z "$registry" ] && [ -n "${KUMONREN_IMAGE_MIRROR:-}" ]; then
    registry=${KUMONREN_IMAGE_MIRROR}/ghcr.io/i-hun
  fi
  registry=${registry:-ghcr.io/i-hun}
  [ -n "$version" ] || fail 'no release version: use a release bundle or set KUMONREN_VERSION'

  run+=(--user "$(id -u):$(id -g)" --workdir "$PWD")
  if [ "$mode" = check ] && [ "$has_output" = yes ]; then
    run+=(--network none)
    [ ! -d "$output" ] || team_mount "$output" readonly
  else
    run+=(--network host --add-host host.docker.internal:host-gateway)
    team_ca "$mode"
    if [ "$mode" != wizard ]; then
      team_config "$mode"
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
        DATABASE_{URL,DIRECT_URL} KUMONREN_S3_{URL,REGION,BUCKET,ACCESS_KEY,SECRET_KEY,PREFIX}; do
        run+=(-e "$name")
      done
      for name in KUMONREN_{OIDC_CLIENT_SECRET,MODEL_KEY,MATTERMOST_TOKEN,SLACK_APP_TOKEN,SLACK_BOT_TOKEN,TELEGRAM_TOKEN}_FILE \
        DATABASE_{URL,DIRECT_URL}_FILE KUMONREN_S3_{ACCESS_KEY,SECRET_KEY}_FILE; do
        run+=(-e "$name")
        file=${!name-}
        [ -z "$file" ] || [ ! -f "$file" ] || team_mount "$file" readonly
      done
    fi
  fi
  exec "${run[@]}" "$registry/kumonren-cli:$version" setup "$@"
}

# Only classify what the host needs to launch the CLI. Leave validation and the
# original argument vector to cli/command.gleam.
setup_command() {
  local i words=0 verb='' team=no mode=wizard output='' has_output=no non_interactive=no
  for ((i = 1; i <= $#; i++)); do
    case "${!i}" in
      --)
        if ((words == 0 && i < $#)); then
          ((i += 1))
          verb=${!i}
        fi
        break ;;
      --help) break ;;
      --output)
        ((i < $#)) || break
        ((i += 1))
        output=${!i}
        has_output=yes ;;
      --non-interactive) non_interactive=yes ;;
      --team)
        case "$words:$verb" in
          0: | 1:check | 1:verify) team=yes ;;
          *) ((i += 1)) ;;
        esac ;;
      --provider | --url | --chat | --chat-url | --project | --model | \
      --target | --idempotency-key | --cursor) ((i += 1)) ;;
      --*) ;;
      *)
        if ((words == 0)); then verb=${!i}; fi
        ((words += 1)) ;;
    esac
  done
  case "$verb" in
    check | verify) mode=$verb ;;
    *)
      if [ "$team" = no ]; then
        cmd_setup "$@"
        return
      fi ;;
  esac
  team_client "$mode" "$has_output" "$output" "$non_interactive" "$@"
}
