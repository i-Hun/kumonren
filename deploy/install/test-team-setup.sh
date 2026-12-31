#!/bin/bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/release" "$work/cwd" "$work/inputs" "$work/home"
cat > "$work/bin/docker" <<'SH'
#!/bin/sh
[ "$1" = run ] || { printf 'unexpected Docker operation: %s\n' "$1" >&2; exit 1; }
printf '%s\n' "$@" > "$DOCKER_ARGUMENTS"
SH
cat > "$work/bin/curl" <<'SH'
#!/bin/sh
touch "$DOCKER_ARGUMENTS.curl"
exit 1
SH
chmod +x "$work/bin/docker" "$work/bin/curl"
export PATH="$work/bin:$PATH" HOME="$work/home" DOCKER_ARGUMENTS="$work/arguments"
export KUMONREN_HOME="$work/personal"
unset KUMONREN_REGISTRY KUMONREN_VERSION
export KUMONREN_IMAGE_MIRROR=mirror.example.test/team KUMONREN_MODEL_KEY=fixture-model-key
export KUMONREN_SETUP_ADMIN_BY=subject
export KUMONREN_CA_FILE='../inputs/ca link.pem' KUMONREN_OIDC_CLIENT_SECRET_FILE="$work/inputs/client-secret"
export KUMONREN_TOKEN=fixture-personal-key KUMONREN_URL=http://fixture-personal.invalid
export OPENAI_API_KEY=unrelated-provider-key
ca="$work/inputs/private CA.pem"
printf 'fixture\n' > "$ca"
ln -s 'private CA.pem' "$work/inputs/ca link.pem"
printf 'fixture\n' > "$work/inputs/client-secret"

expect() { grep -Fxq -- "$1" "$DOCKER_ARGUMENTS" || { printf 'missing %s\n' "$1" >&2; exit 1; }; }
expect_absent() { ! grep -Fq -- "$1" "$DOCKER_ARGUMENTS" || { printf 'unexpected argument: %s\n' "$1" >&2; exit 1; }; }

"$here/bundle.sh" 0.2.0 "$work/assets"
tar -xzf "$work/assets/kumonren-compose.tar.gz" -C "$work/release"
cd "$work/cwd"
"$work/release/kumonren" setup --target compose --output new/nested --team --non-interactive
expect run
expect never
expect mirror.example.test/team/ghcr.io/i-hun/kumonren-cli:0.2.0
expect KUMONREN_MODEL_KEY
expect KUMONREN_OIDC_CLIENT_SECRET_FILE
expect KUMONREN_SETUP_ADMIN_BY
expect "KUMONREN_CA_FILE=$ca"
expect "type=bind,\"source=$ca\",\"target=$ca\",readonly"
expect "type=bind,\"source=$work/inputs/client-secret\",\"target=$work/inputs/client-secret\",readonly"
expect "type=bind,\"source=$work/cwd\",\"target=$work/cwd\""
expect "KUMONREN_COMPOSE_DIR=$work/release"
expect_absent fixture-model-key
expect_absent KUMONREN_REGISTRY=
expect_absent OPENAI_API_KEY
expect_absent KUMONREN_URL
expect_absent KUMONREN_TOKEN
expect_absent /var/run/docker.sock
[ ! -e "$KUMONREN_HOME/.env" ]
[ -f "$work/release/team.yaml" ] && [ -f "$work/release/team-config.sh" ] && [ -x "$work/release/team-up.sh" ]
# Whatever a Compose file of the release mounts from beside it is in the release.
for file in "$work/release"/*.yaml; do
  while read -r mounted; do
    [ -e "$work/release/$mounted" ] || { printf 'missing %s of %s\n' "$mounted" "${file##*/}" >&2; exit 1; }
  done < <(sed -nE 's#^[[:space:]]*- \./([^:]+):.*#\1#p' "$file")
done

# `script` gives stdin and stdout a PTY as in an installed terminal.
export WRAPPER="$work/release/kumonren"
# Expand WRAPPER in script's child shell.
# shellcheck disable=SC2016
wizard='exec "$WRAPPER" setup --team --target compose --output new/nested'
prompt='Private CA PEM path'
transcript=$(printf '%s\n' '../inputs/ca link.pem' | env -u KUMONREN_CA_FILE script -qec "$wizard" /dev/null)
[[ $(grep -Fc "$prompt" <<<"$transcript") = 1 ]]
expect -t
expect "KUMONREN_CA_FILE=$ca"
expect "type=bind,\"source=$ca\",\"target=$ca\",readonly"
transcript=$(script -qec "$wizard" /dev/null </dev/null)
[[ $transcript != *"$prompt"* ]]
expect "KUMONREN_CA_FILE=$ca"
transcript=$(printf '\n' | env -u KUMONREN_CA_FILE script -qec "$wizard" /dev/null)
[[ $(grep -Fc "$prompt" <<<"$transcript") = 1 ]]
expect KUMONREN_CA_FILE=
transcript=$(env -u KUMONREN_CA_FILE script -qec "$wizard --non-interactive" /dev/null </dev/null)
[[ $transcript != *"$prompt"* ]]
transcript=$(env -u KUMONREN_CA_FILE "$WRAPPER" setup --team --target compose --output new/nested </dev/null)
[[ $transcript != *"$prompt"* ]]

run_setup_as() {
  local image=$1
  shift
  "$WRAPPER" setup "$@" || return
  diff -u <(printf '%s\n' "$image" setup "$@") \
    <(tail -n "$(($# + 2))" "$DOCKER_ARGUMENTS")
}

team_dir="$KUMONREN_HOME/team-client"
team_file="$team_dir/client.json"
team_image=mirror.example.test/team/ghcr.io/i-hun/kumonren-cli:0.2.0
mkdir -- check verify --team
while read -r mode output arguments; do
  read -r -a args <<<"$arguments"
  run_setup_as "$team_image" "${args[@]}"
  expect never
  case $mode in
    verify)
      expect host
      expect "KUMONREN_CONFIG=$team_file"
      expect "type=bind,\"source=$team_dir\",\"target=$team_dir\""
      expect "type=bind,\"source=$ca\",\"target=$ca\",readonly"
      expect "KUMONREN_CA_FILE=$ca"
      [[ $(grep -c '^type=bind,' "$DOCKER_ARGUMENTS") = 2 ]]
      [[ $(stat -c %a "$team_dir") = 700 && -O "$team_dir" ]] ;;
    offline)
      path="$work/cwd/$output"
      expect none
      expect "type=bind,\"source=$path\",\"target=$path\",readonly"
      expect_absent KUMONREN_CA_FILE
      expect_absent KUMONREN_CONFIG
      [[ $(grep -c '^type=bind,' "$DOCKER_ARGUMENTS") = 1 ]] ;;
  esac
  expect_absent KUMONREN_TOKEN
  expect_absent KUMONREN_URL
  expect_absent "$KUMONREN_HOME/client"
  [ ! -e "$KUMONREN_HOME/.env" ]
done <<'CASES'
verify - verify --team https://team.invalid
verify - --team verify https://team.invalid
verify - --team -- verify https://team.invalid
verify - verify --team -- https://team.invalid
offline check check --output check
offline check --output check check
offline verify --output verify check
offline --team --output --team check
offline check --output check -- check
CASES

transcript=$(printf '\n' | env -u KUMONREN_CA_FILE script -qec "$wizard --model --non-interactive" /dev/null)
[[ $(grep -Fc "$prompt" <<<"$transcript") = 1 ]]
expect KUMONREN_CA_FILE=

printf '{}\n' > "$team_file"
"$WRAPPER" setup check
expect mirror.example.test/team/ghcr.io/i-hun/kumonren-cli:0.2.0
expect never
expect "KUMONREN_CONFIG=$team_file"
expect "type=bind,\"source=$team_file\",\"target=$team_file\",readonly"
expect "type=bind,\"source=$ca\",\"target=$ca\",readonly"
expect "KUMONREN_CA_FILE=$ca"
[[ $(grep -c '^type=bind,' "$DOCKER_ARGUMENTS") = 2 ]]
expect_absent KUMONREN_TOKEN
expect_absent KUMONREN_URL

# Neither command may follow a symlink into personal data.
not_run() {
  local message
  rm -f "$DOCKER_ARGUMENTS"
  if message=$("$WRAPPER" setup "$@" 2>&1); then
    printf 'expected setup %s to fail before Docker starts\n' "$*" >&2
    exit 1
  fi
  [[ -n $message && ! -e $DOCKER_ARGUMENTS ]]
}
chmod 755 "$team_dir"
not_run verify --team https://team.invalid
not_run check
chmod 700 "$team_dir"
mv "$team_file" "$team_file.saved"
ln -s "$KUMONREN_HOME/client/client.json" "$team_file"
not_run verify --team https://team.invalid
not_run check
rm "$team_file"
mv "$team_file.saved" "$team_file"
mv "$team_dir" "$team_dir.saved"
ln -s "$KUMONREN_HOME/client" "$team_dir"
not_run verify --team https://team.invalid
not_run check
rm "$team_dir"
mv "$team_dir.saved" "$team_dir"
KUMONREN_CA_FILE=../inputs/missing.pem not_run verify --team https://team.invalid

mkdir "$KUMONREN_HOME/client"
cat > "$KUMONREN_HOME/.env" <<'ENV'
KUMONREN_VERSION=0.2.0
KUMONREN_REGISTRY=installed.example.test/kumonren
KUMONREN_PORT=4000
KUMONREN_TOKEN=stored-personal-token
ENV
printf '{}\n' > "$KUMONREN_HOME/client/client.json"
unset KUMONREN_IMAGE_MIRROR KUMONREN_URL KUMONREN_TOKEN
"$work/release/kumonren" setup check
expect ghcr.io/i-hun/kumonren-cli:0.2.0
expect "KUMONREN_CONFIG=$team_file"
expect "type=bind,\"source=$team_file\",\"target=$team_file\",readonly"
expect_absent installed.example.test
expect_absent stored-personal-token
expect_absent KUMONREN_MODEL_KEY

KUMONREN_TOKEN=fixture-personal-key KUMONREN_URL=http://fixture-personal.invalid \
  "$work/release/kumonren" setup check --output .
expect none
expect "type=bind,\"source=$work/cwd\",\"target=$work/cwd\",readonly"
expect_absent KUMONREN_TOKEN
expect_absent KUMONREN_URL
expect_absent KUMONREN_CONFIG

KUMONREN_VERSION=0.4.0 KUMONREN_REGISTRY=explicit.example.test/team KUMONREN_IMAGE_MIRROR=unused \
  KUMONREN_CA_FILE=../inputs/missing.pem "$WRAPPER" setup check --output .
expect explicit.example.test/team/kumonren-cli:0.4.0
expect never
expect none
expect_absent KUMONREN_CA_FILE
expect_absent KUMONREN_CONFIG
[[ $(grep -c '^type=bind,' "$DOCKER_ARGUMENTS") = 1 ]]

"$WRAPPER" login https://personal.invalid
expect installed.example.test/kumonren/kumonren-cli:0.2.0
expect "KUMONREN_CONFIG=$KUMONREN_HOME/client/client.json"
expect_absent never

# A value, or a literal after `--`, must not select a team route on the host.
for arguments in '' '--model check' '--url verify' '--model --team' '-- --team' '-- --output check'; do
  read -r -a args <<<"$arguments"
  run_setup_as installed.example.test/kumonren/kumonren-cli:0.2.0 "${args[@]}"
  expect KUMONREN_SEND_HOOK
  expect "KUMONREN_CONFIG=$KUMONREN_HOME/client/client.json"
  expect_absent never
done
[ ! -e "$DOCKER_ARGUMENTS.curl" ]
