# shellcheck shell=bash
# `kumonren setup` and the ChatGPT plan of an installation. Sourced by kumonren.
# shellcheck disable=SC2154 # `home` is set by kumonren

plan_services=(model-gateway litellm chatgpt-renewer)
plan_settings='KUMONREN_PLAN|KUMONREN_CHATGPT_DIR|KUMONREN_CHATGPT_USER|KUMONREN_PROVIDER_KEYS_FILE|KUMONREN_MODEL_LIST_FILE'

plan_is_on() { [ "$(setting KUMONREN_PLAN)" = chatgpt ]; }

# The wizard of the client, in its container. Secrets go by name, never by value.
run_setup() { # ARGUMENT...
  local name run extra=()
  for name in KUMONREN_SETUP_KEY OPENAI_API_KEY OPENROUTER_API_KEY ANTHROPIC_API_KEY \
    KUMONREN_MATTERMOST_TOKEN KUMONREN_SLACK_APP_TOKEN KUMONREN_SLACK_BOT_TOKEN \
    KUMONREN_TELEGRAM_TOKEN KUMONREN_CHATGPT_DIR KUMONREN_PLAN_ON KUMONREN_PLAN_READY \
    KUMONREN_SETUP_INPUT_PRICE KUMONREN_SETUP_OUTPUT_PRICE; do
    extra+=(-e "$name")
  done
  [[ $KUMONREN_CHATGPT_DIR/ == "$HOME"/* ]] ||
    extra+=(-v "$KUMONREN_CHATGPT_DIR:$KUMONREN_CHATGPT_DIR")
  client_command "${extra[@]}"
  "${run[@]}" setup "$@"
}

# The wizard signs a person in and saves models; what only the host can do, it
# asks for in a file of the client directory.
cmd_setup() { # ARGUMENT...
  local version marker=$home/client/plan-request request status=0
  version=$(setting KUMONREN_VERSION)
  [ -n "$version" ] || fail "Kumonren is not installed in $home"
  refuse_interrupted
  mkdir -p "$home/client" "$home/chatgpt"
  chmod 700 "$home/chatgpt"
  rm -f -- "$marker"
  KUMONREN_URL=http://127.0.0.1:$(setting KUMONREN_PORT)
  KUMONREN_TOKEN=$(setting KUMONREN_TOKEN)
  export KUMONREN_URL KUMONREN_TOKEN KUMONREN_CHATGPT_DIR=$home/chatgpt
  unset KUMONREN_PLAN_ON KUMONREN_PLAN_READY
  ! plan_is_on || export KUMONREN_PLAN_ON=1
  run_setup "$@" || status=$?
  [ -f "$marker" ] || return "$status"
  take_lock
  refuse_interrupted
  read_project
  request=$(cat "$marker")
  rm -f -- "$marker"
  case $request in
    model=*) plan_on "$version" "${request#model=}" ;;
    off) plan_off "$version" ;;
    *) fail "the wizard asked for something unknown" ;;
  esac
  return "$status"
}

# .env with the plan settings replaced by the given lines.
write_plan_settings() { # LINE...
  (
    umask 077
    sed -E "/^($plan_settings)=/d" "$home/.env" >"$home/.env.new" &&
      { [ $# -eq 0 ] || printf '%s\n' "$@" >>"$home/.env.new"; } &&
      mv -f "$home/.env.new" "$home/.env"
  )
}

# The `chatgpt` entry of the example, which is commented out there.
write_model_list() { # VERSION NAME
  local entry
  entry=$(sed -n '/^  # - model_name: chatgpt$/,$ s/^  # /  /p' \
    "$home/releases/$1/models/model-list.example.yaml") || return 1
  [[ $entry == *YOUR-MODEL* ]] || return 1
  printf 'model_list:\n%s\n' "${entry//YOUR-MODEL/$2}" >"$home/model-list.yaml"
}

# All or nothing: on any failure the settings and services are as before.
plan_on() { # VERSION NAME
  local keep status
  [[ $2 =~ ^[A-Za-z0-9][A-Za-z0-9._:-]*$ ]] || fail "not a model name"
  [ -d "$home/chatgpt/serve" ] || fail "the sign-in left no token in $home/chatgpt"
  keep=$(mktemp -d "$home/plan.XXXXXX")
  cp -p "$home/.env" "$keep/env"
  [ ! -f "$home/model-list.yaml" ] || cp -p "$home/model-list.yaml" "$keep/"
  # shellcheck disable=SC2064 # the values of now
  trap "status=\$?; plan_undo '$1' '$keep'; exit \$status" EXIT
  trap 'exit 130' INT TERM HUP
  write_model_list "$1" "$2" || fail "the model list was not written"
  : >"$home/provider-keys.env"
  write_plan_settings KUMONREN_PLAN=chatgpt "KUMONREN_CHATGPT_DIR=$home/chatgpt" \
    "KUMONREN_CHATGPT_USER=$(id -u):$(id -g)" \
    "KUMONREN_PROVIDER_KEYS_FILE=$home/provider-keys.env" \
    "KUMONREN_MODEL_LIST_FILE=$home/model-list.yaml"
  pull_images "$1" || fail "not every image of the plan is here"
  # The gateway and LiteLLM read the model list only when they start.
  compose "$1" rm --stop --force "${plan_services[@]}" </dev/null
  start_services "$1" || fail "the services of the plan did not start"
  KUMONREN_SETUP_KEY=$(setting KUMONREN_MODEL_KEY)
  export KUMONREN_SETUP_KEY KUMONREN_PLAN_ON=1 KUMONREN_PLAN_READY=1
  run_setup --provider chatgpt || fail "the plan was not connected, so it is off again"
  trap - EXIT INT TERM HUP
  rm -rf -- "$keep"
  unset KUMONREN_PLAN_READY
  if [ -f "$home/client/plan-request" ]; then
    [ "$(cat "$home/client/plan-request")" != off ] || plan_off "$1"
    rm -f -- "$home/client/plan-request"
  fi
}

plan_undo() { # VERSION KEPT
  trap - EXIT INT TERM HUP
  if ! grep -qx KUMONREN_PLAN=chatgpt "$2/env" && plan_is_on; then
    compose "$1" rm --stop --force "${plan_services[@]}" </dev/null ||
      say "the services of the plan were not removed" >&2
  fi
  mv -f "$2/env" "$home/.env"
  if [ -f "$2/model-list.yaml" ]; then
    mv -f "$2/model-list.yaml" "$home/model-list.yaml"
  else
    rm -f -- "$home/model-list.yaml"
  fi
  plan_is_on || rm -f -- "$home/provider-keys.env"
  rm -rf -- "$2"
  start_services "$1" || say "Kumonren did not start again. Run: kumonren install" >&2
}

plan_off() { # VERSION
  plan_is_on || return 0
  compose "$1" rm --stop --force "${plan_services[@]}" </dev/null ||
    fail "the services of the plan were not removed: run kumonren setup again"
  write_plan_settings
  rm -f -- "$home/model-list.yaml" "$home/provider-keys.env"
  start_services "$1" || fail "Kumonren did not start without the plan. Run: kumonren install"
}

# The end of `install`. A skipped or failed setup does not fail it.
offer_setup() { # VERSION
  local command=("$home/releases/$1/kumonren" setup) arguments
  [ -f "$home/releases/$1/plan.sh" ] || return 0
  # install.sh comes through a pipe: the person is at the terminal, if there is one.
  if (: </dev/tty) 2>/dev/null; then
    KUMONREN_HOME=$home "${command[@]}" </dev/tty ||
      say "Setup did not finish. Run it later: kumonren setup"
    return 0
  fi
  say "Connect a model: kumonren setup"
  [ -n "${KUMONREN_SETUP_PROVIDER:-}" ] || return 0
  arguments=(--non-interactive --provider "$KUMONREN_SETUP_PROVIDER")
  [ -z "${KUMONREN_SETUP_MODEL:-}" ] || arguments+=(--model "$KUMONREN_SETUP_MODEL")
  [ -z "${KUMONREN_SETUP_URL:-}" ] || arguments+=(--url "$KUMONREN_SETUP_URL")
  KUMONREN_HOME=$home "${command[@]}" "${arguments[@]}" ||
    say "Setup did not finish. Run it later: kumonren setup"
}

# The plan configuration, not single-use ChatGPT credentials. Keep those live.
copy_plan() { # DIRECTORY
  local name
  for name in model-list.yaml provider-keys.env; do
    [ ! -e "$home/$name" ] || cp -a "$home/$name" "$1/$name" || return 1
  done
}

restore_plan() { # DIRECTORY
  local name
  for name in model-list.yaml provider-keys.env; do
    [ -e "$1/$name" ] || continue
    rm -rf -- "${home:?}/$name" && cp -a "$1/$name" "$home/$name" || return 1
  done
}
