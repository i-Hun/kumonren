#!/bin/bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/release" "$work/cwd" "$work/inputs" "$work/home" "$work/personal/client"
cat > "$work/bin/docker" <<'SH'
#!/bin/sh
printf '%s\n' "$@" > "$DOCKER_ARGUMENTS"
SH
chmod +x "$work/bin/docker"
export PATH="$work/bin:$PATH" HOME="$work/home" DOCKER_ARGUMENTS="$work/arguments"
export KUMONREN_HOME="$work/personal"
unset KUMONREN_REGISTRY KUMONREN_VERSION
export KUMONREN_IMAGE_MIRROR=mirror.example.test/team KUMONREN_MODEL_KEY=fixture-model-key
export KUMONREN_SETUP_ADMIN_BY=subject
export KUMONREN_CA_FILE=../inputs/ca.pem KUMONREN_OIDC_CLIENT_SECRET_FILE="$work/inputs/client-secret"
export KUMONREN_TOKEN=fixture-personal-key KUMONREN_URL=http://fixture-personal.invalid
export OPENAI_API_KEY=unrelated-provider-key
printf 'fixture\n' > "$work/inputs/ca.pem"
printf 'fixture\n' > "$work/inputs/client-secret"

expect() { grep -Fxq -- "$1" "$DOCKER_ARGUMENTS" || { printf 'missing %s\n' "$1" >&2; exit 1; }; }
reject() { ! grep -Fq -- "$1" "$DOCKER_ARGUMENTS" || { printf 'unexpected argument: %s\n' "$1" >&2; exit 1; }; }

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
expect "type=bind,\"source=$work/inputs/ca.pem\",\"target=$work/inputs/ca.pem\",readonly"
expect "type=bind,\"source=$work/inputs/client-secret\",\"target=$work/inputs/client-secret\",readonly"
expect "type=bind,\"source=$work/cwd\",\"target=$work/cwd\""
expect "KUMONREN_COMPOSE_DIR=$work/release"
reject fixture-model-key
reject KUMONREN_REGISTRY=
reject OPENAI_API_KEY
reject KUMONREN_URL
reject KUMONREN_TOKEN
reject /var/run/docker.sock
[ ! -e "$KUMONREN_HOME/.env" ]
[ -f "$work/release/team.yaml" ] && [ -f "$work/release/team-config.sh" ] && [ -x "$work/release/team-up.sh" ]

cat > "$KUMONREN_HOME/.env" <<'ENV'
KUMONREN_VERSION=0.2.0
KUMONREN_REGISTRY=installed.example.test/kumonren
KUMONREN_PORT=4000
KUMONREN_TOKEN=stored-personal-token
ENV
printf '{}\n' > "$KUMONREN_HOME/client/client.json"
unset KUMONREN_IMAGE_MIRROR KUMONREN_URL KUMONREN_TOKEN
"$work/release/kumonren" setup check
expect installed.example.test/kumonren/kumonren-cli:0.2.0
expect "KUMONREN_CONFIG=$KUMONREN_HOME/client/client.json"
expect "type=bind,\"source=$KUMONREN_HOME/client/client.json\",\"target=$KUMONREN_HOME/client/client.json\",readonly"
reject stored-personal-token
reject KUMONREN_MODEL_KEY

KUMONREN_TOKEN=fixture-personal-key KUMONREN_URL=http://fixture-personal.invalid \
  "$work/release/kumonren" setup check --output .
expect none
expect "type=bind,\"source=$work/cwd\",\"target=$work/cwd\",readonly"
reject KUMONREN_TOKEN
reject KUMONREN_URL
reject KUMONREN_CONFIG

"$work/release/kumonren" setup
expect KUMONREN_SEND_HOOK
expect "KUMONREN_CONFIG=$KUMONREN_HOME/client/client.json"
reject never
